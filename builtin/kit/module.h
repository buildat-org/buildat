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
	// [KIT_SCENE_PACKAGES] It reads the listed scenes (listed = true:
	// c.listed, each scene with a kit/scene_info listing it)
	bool listed = false;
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
	// [KIT_INPUT_ACTIONS] The actions they hold: when pressed and when
	// "held" last came (game_us); their allowance of acts (time_us)
	std::map<ss_, std::pair<int64_t, int64_t>> held;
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
// {key:<action>}, ui.lua's {value:time}, {value:time1} and {value:int});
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

struct Module: public interface::Module, public Interface
{
	interface::Server *m_server;
	bool m_hosted = false;
	// [KIT_GAME_NOT_HOSTED] Why the app's last game did not load, kept
	// over the app's reload into no game (host()): what the agents are told
	ss_ m_not_hosted;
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
	// one call's), and the box's count (start_box(): a new box knows no
	// build under way)
	int64_t m_build_left = 0;
	uint64_t m_box_n = 0;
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
	ss_ local_refusal(const ss_ &name, const ss_ &source, const ss_ &client);
	ss_ local_rights(size_t peer);
	ss_ types_session();
	bool get_local(const ss_ &name, json::Value &out, ss_ &why);
	ss_ local_used(const ss_ &name);
	ss_ install_local(const ss_ &name, const json::Value &row, ss_ &what,
			bool strict = false);
	size_t local_reloaded(const ss_ &name, const ss_ &by);
	static ss_ type_edits(const json::Value &edits, ss_ &source, ss_ &client);
	bool put_local(Peer &p, const ss_ &name, bool del, const ss_ &source,
			const ss_ &client, ss_ &what, ss_ &why);
	sm_<ss_, int64_t> m_type_slow;
	bool undo_local(const Change &c, Peer &p, ss_ &why);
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
	bool ui_visible(uint64_t id, uint64_t player, int depth = 0);
	void own_voxels();
	void queue_run(const Run &r);
	json::Value listed_scenes(const Entity *of = nullptr);
	ss_ actor_scene(const ss_ &by);
	uint64_t named_in_scene(const ss_ &name, const ss_ &by, ss_ &why);
	void deliver(uint64_t to, const ss_ &input, const json::Value &value,
			const ss_ &by, int hops, uint64_t from = 0, const ss_ &output = "");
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
	void joined(size_t peer);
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

	ss_ bot_name(const Entity &e)
	{
		const Instance *in = bot_comp(e);
		const ss_ n = in ? jstr(in->params, "name") : ss_();
		return (n.empty() ? ss_("Bot") : n)+" "+itos(e.id);
	}
	const Entity *bot_of(const ss_ &by);
	uint64_t actor_id(const ss_ &by);
	void bot_player_types(Entity &e);
	ss_ bot_car(const Entity &e, const ss_ &scene);
	void bot_put(uint64_t id, const double w[3], double yaw);
	uint64_t bot_carries(uint64_t bot);
	uint64_t region_team(const Entity &at);
	const Entity *goal_target(const Entity &g, const Instance &in,
			uint64_t actor, const double w[3]);
	bool usable_now(const Entity &t);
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
				ty.decl.get("seat").is_true() && vehicle_of(e)));
	}
	bool has_seat(const Entity &e);
	bool may_use(size_t peer, const Entity &e, const Instance &in, ss_ *why);
	void seat(size_t peer, uint64_t id);
	void unseat(size_t peer, Body &b, bool put = true);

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
			const ss_ &why, size_t except = 0, uint64_t from = 0);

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
	void actions_held();
	void on_joined(const network::NewClient &nc);
	void on_left(const network::OldClient &old);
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

	// ---- [KIT_AGENTS] A builder's agent, by MCP (apps/workbench/README.txt)
	//
	// POST /api/v1/mcp: JSON-RPC 2.0 as MCP's Streamable HTTP transport has
	// it, protocol 2025-11-25 and the two before, a JSON answer to each
	// request (no SSE stream, no session id), from a builder's own agentic
	// tool with an agent token of theirs (accounts/api.h) as its bearer
	// token. Its tools are Kit's edit ops, run as a peer of the network's
	// with no socket (add_local_peer()) named "<account>'s agent": its edits
	// logged and undone as that name's, in the default session's live round
	// ([KIT_AGENT_NEXT_1] 2: or its draft's); in the builders' list from its
	// first call to agent_idle_us() after its last. Its rights are its
	// account's at each call, an admin's only with an admin token
	// (account_of(), can_edit_u()); what Kit refuses it is the tool's error
	// text. No CORS: a request with an Origin (a page in a
	// browser) is refused. Its reads are what the account's editor shows;
	// its prefabs and voxel types are under the account's name. The guide
	// (agent_guide()) is the initialize answer's instructions, which Claude
	// Code puts into the model's context (a resource it only lists), cut to
	// its 4096 characters; get_guide gives it whole.
	// A revoked token's agent leaves at once (accounts:agent_revoked), and a
	// deleted account's.
	// simplified: an account's tokens share one agent name, so one undo
	// stack. An agent has no body: voxels are edited and read only where a
	// player has their sections loaded
	struct Agent
	{
		size_t peer = 0;
		ss_ account, scope, label;
		int64_t last_us = 0;
		// [KIT_AGENT_NEXT_1] its last place (an edit's pos or at, and its
		// scene): where the server's camera looks with no pose given
		bool has_at = false;
		double at[3] = {0, 0, 0};
		ss_ at_scene;
	};
	// (BUILDAT_AGENT_IDLE_S for a check, 300)
	static int64_t agent_idle_us()
	{
		const char *e = getenv("BUILDAT_AGENT_IDLE_S");
		const int s = e ? atoi(e) : 0;
		return (s > 0 ? s : 300) * 1000000LL;
	}
	// Requests a token makes a minute; tokens matching nothing an address's
	// network sends
	static const int AGENT_CALLS = 120, AGENT_FAILS = 30;
	// By the token's id (its sha256), and the peers' token ids
	sm_<ss_, Agent> m_agents;
	sm_<size_t, ss_> m_agent_peers;
	// What the network sends an agent's peer during its call (on the
	// sender's thread); between its calls, its Try's answers, its watch's
	// emits and warnings (get_events), the last AGENT_EVENTS of them
	struct AgentBox
	{
		std::mutex m;
		size_t want = 0;
		sv_<std::pair<ss_, ss_>> got;
		std::map<size_t, std::deque<std::pair<ss_, ss_>>> later;
	};
	static const size_t AGENT_EVENTS = 50, AGENT_EVENT_BYTES = 2000;
	sp_<AgentBox> m_agent_box = std::make_shared<AgentBox>();
	// The last edit's or undo's text, as its log line says it
	ss_ m_edit_what;

	// [KIT_AGENT_FEEDBACK_1117] 11: who changed the game, what and when
	// (get_history), the newest last; the same again within a minute
	// counted in times. Recorded where an edit is said: on_edit()'s
	// m_edit_what, put_local(), edit_voxel(), terrain(), publish(),
	// checkpoint_restore(), import_scene(), keep(), save_as_start()
	// simplified: in memory, the last HISTORY_MAX; gone at a restart (the
	// log keeps the lines)
	struct Change1
	{
		int64_t t = 0;
		ss_ by, what, where;
		int64_t times = 1;
	};
	std::deque<Change1> m_history;
	static const size_t HISTORY_MAX = 500;
	// [KIT_AGENT_NEXT_2] a batch running: its ops one line, after
	bool m_batch = false;
	void history(const ss_ &by, const ss_ &what);
	static ss_ utc_text(int64_t t);
	ss_ agent_history(const json::Value &a, bool &failed);

	// A tool: Kit's edit op it is and the arguments it passes on (its
	// schema's properties, over the defaults), or a read ("=...")
	struct AgentTool
	{
		const char *name, *op, *about, *schema, *defaults;
		// [KIT_AGENT_FEEDBACK_1117] 14: listed only for a token that may use
		// it: "admin" (an admin token's), "publisher" (publishes as the
		// server); the dispatch refuses the others as ever
		const char *who;
	};
	static const sv_<AgentTool> &agent_tools();
	const Agent *agent_of(size_t peer);

	// The endpoint (accounts/mcp.h): Kit's tools and its agents
	accounts::mcp::Endpoint m_mcp;
	void on_http(const network::HttpRequest &r);
	size_t agent_peer(const accounts::Interface::AgentToken &at);
	void on_agent_revoked(const accounts::Login &l);

	void on_account_deleted(const accounts::Login &l)
	{
		drop_agents("its account was deleted", [&](const ss_ &, const Agent &a){
			return a.account == l.name;
		});
	}
	void drop_agents(const char *why,
			const std::function<bool(const ss_&, const Agent&)> &which);
	void drop_agent(const ss_ &id, const char *why);
	ss_ agent_import_scene(size_t peer, const json::Value &a, bool &failed);
	ss_ not_hosted_text();
	ss_ agent_tool(const accounts::Interface::AgentToken &at,
			const AgentTool &t, const json::Value &args, bool &failed);
	ss_ agent_op(Peer &p, size_t peer, const AgentTool &t,
			const json::Value &a, bool &failed);
	bool agent_edit(size_t peer, const json::Value &e, ss_ &refused,
			ss_ &warnings);
	ss_ agent_voxels(Peer &p, size_t peer, const json::Value &a, bool &failed,
			bool all = false);

	// ---- [KIT_AGENT_NEXT_2] 4: batch and scatter_prefab. A batch's ops run
	// as their tools alone run them (agent_op(), agent_voxels()), in order,
	// on an undo stack of their own whose changes are merged into one; one
	// refused: those before it taken back as an undo does, nothing kept and
	// nothing in the history. Its writes are capped as one call's: cells as
	// one edit_voxels writes, samples as one edit_terrain
	static const size_t MAX_BATCH = 64;
	ss_ agent_batch(bool scatter, Peer &p, size_t peer, const json::Value &a,
			bool &failed);
	static json::Value with_ids(const json::Value &v, size_t i,
			const sv_<uint64_t> *made, ss_ &why);
	bool scatter_ops(const Peer &p, const json::Value &a,
			sv_<std::pair<const AgentTool*, json::Value>> &ops, ss_ &title,
			ss_ &why);
	ss_ agent_show(Peer &p, size_t peer, const json::Value &a, bool &failed);
	size_t show_to(const ss_ &account, const json::Value &m);
	ss_ agent_put_sound(Peer &p, size_t peer, const json::Value &a,
			bool &failed);

	// blip1's parameters: name, range and default, in the compact form's
	// order (blip_gen.lua's G.PARAMS; sfxr's 23 first)
	struct BlipParam
	{
		const char *name;
		double lo, hi, def;
	};
	static const sv_<BlipParam> &blip_params();
	static const size_t BLIP_SFXR = 23;
	static const char *blip_b64()
	{
		return "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
	}
	static const char *const *blip_waves()
	{
		static const char *const w[] = {"square", "saw", "sine", "noise",
			"triangle"};
		return w;
	}
	static int64_t blip_q(const BlipParam &d, double x)
	{
		return d.lo < 0 ? (int64_t)std::floor(x * 2047 + 0.5) + 2047 :
				(int64_t)std::floor(x * 4095 + 0.5);
	}
	static bool blip_pack(const json::Value &t, ss_ &out, ss_ &why,
			bool layer = false);
	static bool blip_unpack(const ss_ &s, json::Value &t, ss_ &why);

	// ---- [KIT_AGENT_VISUALS] 2: **get_view**, an agent's pictures. A
	// client of the agent's own account (joined as it in accounts: the
	// builder's own, or one the agent runs itself by its token, accounts.cpp's
	// agent_login()) in the agent's session, else ([KIT_AGENT_NEXT_1]) the
	// server's camera (below), is sent "kit:view" {id, camera, budget, views:
	// [{w, h, pos, look_at or yaw and pitch, ortho, far}]}; it draws each view
	// with an off-screen camera of its own (client_lua/module.lua) and
	// answers "kit:view" "<id> <k> <settled>\n<PNG>" a view (or why not in
	// place of the PNG); all in, they answer the agent's call (MCP image
	// content, m_mcp_defer). An answer is taken only from the client asked,
	// for the id it was given (a random one), within VIEW_TIMEOUT_US (the
	// camera's: CAMERA_CALL_US from the call); a PNG of the size asked,
	// MAX_VIEW_BYTES at most, its IHDR read before it is decoded, decoded and
	// made again (the agent gets only what decoded). Another account's
	// client is never asked. One call an agent at a time.
	// simplified: the client in the agent's scene first, else the first
	struct ViewWait
	{
		size_t client = 0, agent = 0;
		ss_ account, scene, who;
		uint64_t session = 0;
		int64_t since = 0, deadline = 0;
		// The request (sent once a client is there: the camera's when it is
		// in), each view's words, PNG or why not, its compare key, whether
		// it was drawn before its loading settled
		json::Value q;
		sv_<ss_> what, png, why, key;
		std::vector<bool> early;
		size_t done = 0;
		bool camera = false, compare = false;
		// Where the camera loads round
		double at[3] = {0, 0, 0};
		// [KIT_REPORT_1123] the play_input run whose picture step it is
		ss_ run;
	};
	std::map<ss_, ViewWait> m_view_waits; // by the request's id
	static const int VIEW_MAX_W = 1024, VIEW_MAX_H = 768;
	static const int64_t VIEW_TIMEOUT_US = 5000000;
	static const size_t MAX_VIEW_BYTES = 4 << 20;
	// [KIT_AGENT_NEXT_1] The views of a call and their pixels together
	static const size_t VIEWS_MAX = 8;
	static const int64_t VIEW_CALL_PIXELS = 1024 * 768 * 2;
	// compare's: an account's last pictures, the newest last
	struct LastView
	{
		ss_ key, png;
		int64_t at = 0;
	};
	std::map<ss_, std::deque<LastView>> m_view_last;
	static const size_t VIEW_LAST = 8;
	ss_ view_pose(const json::Value &a, json::Value &o);
	static ss_ view_size(const json::Value &a, int wh[2]);
	static ss_ view_what(const json::Value &v);
	bool view_bounds(uint64_t id, double c[3], double &r);
	void view_extent(const ss_ &scene, double a[4], double &top);
	ss_ session_where(uint64_t id);
	ss_ agent_view(Peer &p, size_t peer, const json::Value &a, bool &failed);
	ss_ view_png(const ViewWait &w, size_t k, const ss_ &body, ss_ &png);
	void on_view(const network::Packet &packet);
	void view_answer(std::map<ss_, ViewWait>::iterator it, const ss_ &late);
	void view_tick(size_t left = 0);

	// ---- [KIT_AGENT_NEXT_1] **The server's camera**: a headless client of
	// the server's own, which draws an agent's get_view when no client of
	// its account is in the agent's session, and plays a body for it
	// (play_join, 3a below). src/server/confine.h's launcher, forked before
	// the server's box, starts it in a box of its own: on SDL's offscreen
	// driver (tried first; EGL and a GL, Mesa's llvmpipe with no GPU), else
	// on the X display the host gave (--camera-display), else
	// refused saying what the host needs. One a server (Host::camera: the
	// app's), started at the first need, stopped unused for
	// camera_idle_us() (BUILDAT_CAMERA_IDLE_S, 180) and when the Host turns
	// it off (accounts' camera_on(), the Accounts page). It logs in by a
	// secret made here for that start (accounts' expect_camera(): once,
	// from loopback): no account, no rights, no body unless it plays
	// (Peer::still), not in the counts. It goes to the agent's session and
	// scene before it draws, and loads round the pose (world_peer).
	struct ServerCamera: accounts::mcp::Camera
	{
		ServerCamera(): accounts::mcp::Camera(MODULE){}
		int64_t moved = 0;
		// [3a] whose agent it plays for ("": none) and that agent's peer;
		// play_input's emits while it runs
		ss_ play;
		size_t play_agent = 0;
		bool rec = false;
		uint64_t rec_session = 0, rec_player = 0;
		json::Value events = json::array();
		// An entity's output again: counted on its first entry (its index in
		// events by "<id>:<output>"); outputs muted ("<output>" or
		// "<id>:<output>") and the emits they left out
		std::map<ss_, unsigned> event_at;
		sv_<ss_> mute;
		int64_t muted = 0;
	} m_cam;
	// A call's answer within the network's 10 s (take_pub_jobs' 8)
	static const int64_t CAMERA_CALL_US = accounts::mcp::Camera::CALL_US;
	static const int64_t CAMERA_JOIN_US = accounts::mcp::Camera::JOIN_US;
	static const int64_t PLAY_IDLE_US = 120000000;

	static int64_t camera_idle_us()
	{
		return accounts::mcp::Camera::idle_us();
	}

	void camera_say(const ss_ &line)
	{
		m_cam.say(line);
	}

	void camera_pace(bool slow)
	{
		m_cam.pace(slow);
	}

	// "" when it may run, else why not
	ss_ camera_allowed()
	{
		return m_cam.allowed(m_server, m_host.camera);
	}

	// Started unless it runs: "" or why not
	ss_ camera_start()
	{
		return m_cam.start(m_server, m_host.camera);
	}

	void camera_stop(const ss_ &why)
	{
		m_cam.stop(m_server, why, [&](){ play_end(why); });
	}

	// The launcher's answers
	void camera_read()
	{
		m_cam.read_answers(m_server);
	}
	bool camera_busy();
	void camera_tick();

	// The joined client named CAMERA_NAME that accounts says is the
	// camera; its name: its own, or while it plays its agent's
	ss_ camera_name(size_t peer, const ss_ &app_name)
	{
		if(!m_cam.joined(m_server, peer, app_name))
			return app_name;
		return m_cam.play.empty() ? app_name : m_cam.play+"'s agent";
	}
	void on_camera_ready(const network::Packet &packet);
	bool camera_place(ViewWait &w);
	void camera_send(ViewWait &w);

	// ---- [KIT_AGENT_NEXT_1] 3a: **Play**: the server's camera plays a
	// body for an agent (play_join) as a player's client does, its inputs
	// the client's drive commands (doc/client_commands.txt) sent through
	// the launcher, so the body moves as a player's would, predicted and
	// all; Kit's input actions are pressed here, as its client's
	// "kit:action" would. The round must run in the agent's session. Its
	// body is "<account>'s agent", a guest's (gone as it leaves): play_leave,
	// PLAY_IDLE_US unused or its agent gone give it back
	// [KIT_REPORT_1123] (2) play_input's steps, run in order on the
	// server's ticks: keys held for seconds (looks, jumps, uses first), a
	// press on the body's screen, a try_input as the body, a wait, a
	// picture of its screen ([KIT_PLAY_PICTURE_UI] its UI drawn over it)
	struct PlayStep
	{
		char kind = 'k'; // keys, press, try_input (t), wait, picture (i)
		sv_<ss_> cmds, actions; // keys': its drive commands, actions held
		double secs = 0; // keys' or wait's
		json::Value arg; // press's id or label; try_input's arguments
		int64_t row = 0;
		int wh[2] = {512, 384};
		bool settle = false; // (the flat picture: once its loading settled)
	};
	struct PlayPicture
	{
		size_t step = 0;
		double t = 0;
		int wh[2] = {0, 0};
		ss_ png, why;
		bool early = false;
	};
	struct PlayWait
	{
		size_t agent = 0;
		ss_ id;
		int64_t since = 0, deadline = 0;
		double from[3] = {0, 0, 0};
		sv_<ss_> actions; // held till the end (a press's action)
		double secs = 0; // its keys' and waits' time
		bool flat = false;
		sv_<PlayStep> steps;
		size_t k = 0; // the step running
		int64_t until = 0; // a wait's end
		ss_ view, note; // a picture's request; why a step could not run
		std::vector<PlayPicture> pics;
	};
	PlayWait m_play; // id "": none
	static const size_t PLAY_STEPS = 16, PLAY_PICTURES = 4;
	static constexpr double PLAY_SECONDS = 6;
	json::Value play_body();
	json::Value screen_buttons(const Peer &pe);
	ss_ shown_text(ss_ s, const json::Value &value, const ss_ &scene);
	json::Value screen_texts(const Peer &pe);
	ss_ press_target(const Peer &pe, const json::Value &press, int64_t &id,
			int64_t &row, ss_ &action);

	// [KIT_AGENT_PLAY_TEXTS] play_join held while the camera starts or goes
	// to the agent's scene (its answer later, as a publish's: m_mcp_defer),
	// tried again each tick (play_retry()) and answered once it plays, or
	// after CAMERA_CALL_US "Still starting" (an error: call again); the
	// scene the body left said in the answer. The other play ops need no
	// hold: play_input and play_leave have a body only once the camera is in
	struct PlayHold
	{
		size_t agent = 0;
		ss_ moved, why;
	};
	PlayHold m_hold;
	ss_ play_hold(size_t peer, const ss_ &moved, const ss_ &why, bool &failed);
	void play_retry();
	ss_ agent_play(const ss_ &op, Peer &p, size_t peer, const json::Value &a,
			bool &failed);
	ss_ play_keys(const json::Value &a, PlayStep &st, uint64_t sid);
	ss_ play_step(const json::Value &s, PlayStep &st, Peer &p, size_t peer,
			uint64_t sid);
	ss_ play_next();

	// A step that could not run: the run ends there (on the next tick)
	void play_stop(const ss_ &why)
	{
		m_play.note = "steps["+itos(m_play.k)+"] did not run: "+why;
		m_play.k = m_play.steps.size();
	}

	void play_go()
	{
		const ss_ why = play_next();
		if(!why.empty())
			play_stop(why);
	}
	void play_picture_ask(const PlayStep &st);
	void play_picture(const ViewWait &v, const ss_ &late);
	void play_fired(const Entity &e, const ss_ &output, const json::Value &value,
			const ss_ &by);
	void on_play_done(const network::Packet &packet);
	void play_finish(const ss_ &note, bool failed = false);
	void play_wait_end(const ss_ &why);
	void play_end(const ss_ &why);
	ss_ agent_state(const Peer &p, const json::Value &a, bool &failed);
	ss_ agent_types(const ss_ &type, bool &failed);
	ss_ agent_read(Peer &p, size_t peer, const ss_ &op, const json::Value &a,
			bool &failed);
	ss_ agent_get_voxels(const Peer &p, const json::Value &a, bool &failed);
	ss_ agent_get_ground(const Peer &p, const json::Value &a, bool &failed);
	json::Value agent_goals();
	bool side_clipped(const Entity &e, double &front, double &clip,
			std::map<ss_, double> *clips = nullptr);
	ss_ side_clip_note(const sv_<std::pair<uint64_t, json::Value>> &change);
	void level_warnings(json::Value &out);
	sv_<ss_> placeholder_warnings(const std::set<uint64_t> *only = nullptr);
	void agent_move(size_t peer, uint64_t to);
	ss_ agent_draft(bool make, size_t peer, bool &failed);
	ss_ agent_publish(size_t peer, const json::Value &a, bool &failed);
	void draft_again();
	static void checkpoint_caps(size_t &count, size_t &bytes);
	std::map<ss_, size_t> checkpoints();
	ss_ checkpoint_row(const ss_ &by, size_t &ents, size_t &cells);
	bool checkpoint_put(const ss_ &name, const ss_ &by, ss_ &why, size_t &bytes,
			size_t &ents, size_t &cells);
	static bool checkpoint_edits(const json::Value &c, json::Value &edits,
			ss_ &why);
	ss_ checkpoint_list();
	ss_ agent_checkpoint(bool restore, Peer &p, const json::Value &a,
			bool &failed);
	ss_ checkpoint_restore(const ss_ &who, const ss_ &name, bool &failed);

	// ---- diff: two compositions (load_composition()'s form), was -> now,
	// and the voxel cells changed, each list DIFF_LIST at most (the rest
	// counted in "<list>_more")
	static const unsigned DIFF_LIST = 40;
	struct DiffOut
	{
		json::Value o = json::object();
		std::map<ss_, size_t> n;
		void add(const ss_ &list, const json::Value &v)
		{
			if(n[list]++ < DIFF_LIST){
				if(!o.get(list).is_array())
					o.set(list, json::array());
				o[list].append(v);
			} else {
				o.set(list+"_more", (int64_t)(n[list] - DIFF_LIST));
			}
		}
	};
	typedef sv_<std::pair<ss_, std::array<int, 3>>> DiffCells;

	static ss_ jtext(const json::Value &v)
	{
		return v.is_undefined() ? ss_() : v.stringify();
	}
	void diff_entities(const json::Value &was, const json::Value &now,
			DiffOut &d);
	static void edit_map(const json::Value &sj,
			std::map<std::array<int, 3>, ss_> &m);
	void diff_cells(const DiffCells &cells, DiffOut &d);
	ss_ agent_diff(const json::Value &a, bool &failed);

	// ---- [KIT_AGENT_NEXT_1] 3b: a playtest. N bots (the kit/bot prefab's)
	// made in play, joining as players do (bot_joins(): a spawner of players
	// puts them), in the agent's draft from its start again (draft_again()),
	// or in the main round started for it (main, Stopped only), for M seconds
	// of game time (game_us(): real time, unless the server runs with a
	// --sim-rate; Kit has no rate of its own); then the world back at its
	// start (the draft's again, the main round's Stop). One at a time a
	// server. Each bot's goals done (a kit/goal's done by it: its finish one
	// whose done links to no other goal), deaths (player_death()), stuck
	// outputs (kit/bot's), and its place every 0.5 s: a stuck spell where it
	// moved under STUCK_M in STUCK_US, the spells clustered within 3 cells
	// as the report's stuck spots; the goal warnings at its start.
	// simplified: no map picture with the spots marked (get_view's preset
	// map of the area shows the place)
	static constexpr double STUCK_M = 1.5;
	static const int64_t STUCK_US = 4000000;
	static const unsigned TEST_LIST = 20;
	struct Playtest
	{
		struct Bot
		{
			ss_ name, outcome;
			json::Value goals = json::array(), deaths = json::array(),
					stuck = json::array();
			size_t n_goals = 0, n_deaths = 0, n_stuck = 0;
			double finished = -1;
			// Its last place, and where and when it last moved STUCK_M
			double at[3] = {0, 0, 0}, from[3] = {0, 0, 0};
			int64_t from_us = 0;
			bool held = false, seen = false;
		};
		struct Spot
		{
			double p[3];
			double t;
			uint64_t bot;
		};
		bool on = false, main = false;
		uint64_t session = 0;
		ss_ by, scene, ended;
		int64_t started = 0, until = 0, next = 0, stopped = 0;
		int seconds = 0;
		json::Value warnings = json::array();
		std::map<uint64_t, Bot> bots;
		sv_<Spot> spots;
	};
	Playtest m_test;

	static double round1(double v){ return std::round(v * 10) / 10; }
	static json::Value vec1(const double p[3]);
	double test_t()
	{
		return round1((interface::os::game_us() - m_test.started) / 1e6);
	}
	static void test_add(json::Value &list, size_t &n, const json::Value &v)
	{
		if(n++ < TEST_LIST)
			list.append(v);
	}
	ss_ playtest_start(Peer &p, const json::Value &a, bool &failed);
	uint64_t test_bot(const ss_ &scene);
	void playtest_tick();
	void playtest_sample(int64_t now);
	ss_ playtest_outcome(uint64_t id, const Playtest::Bot &tb);
	static ss_ ftos1(double v)
	{
		char b[32];
		snprintf(b, sizeof b, "%.1f", v);
		return b;
	}
	void playtest_end(const ss_ &why);
	void playtest_fired(const Entity &e, const Instance &in, const ss_ &output,
			const json::Value &value, const ss_ &by);
	void playtest_death(uint64_t bot, const ss_ &by, const ss_ &type);
	json::Value playtest_json();
	ss_ playtest_report(bool &failed);
	static bool has_view();
	static ss_ agent_music();
	ss_ agent_visuals();
	ss_ agent_guide(const ss_ &who, bool full);
	void set_editor(const ss_ &player, bool can);
	ss_ account_of(size_t peer, bool *admin = nullptr);
	bool is_builder(const ss_ &account);

	// Edit rights: the app's word for the name it gave the player, else
	// builtin/accounts': the admin, and the accounts the admin made
	// builders. By the peer's account, not the app's name for it: a name
	// the app makes up may be someone's account
	bool can_edit(size_t peer)
	{
		SessionScope sc(*this, session_of_peer(peer));
		return can_edit_u(peer);
	}
	bool can_edit_u(size_t peer);
	bool can_edit_account(const ss_ &account);

	// [KIT_BUILDER_PLAY_RULES] In edit mode now (api.h)
	bool is_editing(size_t peer)
	{
		SessionScope sc(*this, session_of_peer(peer));
		return is_editing_u(peer);
	}

	bool is_editing_u(size_t peer)
	{
		auto pi = m_peers.find(peer);
		return pi != m_peers.end() && pi->second.editing && can_edit(peer);
	}
	void recheck_rights();

	// The player is told, so a new builder's client says it may edit now
	void on_privs(const accounts::Login &login)
	{
		each_session([&]{ on_privs_u(login); });
	}
	void on_privs_u(const accounts::Login &login);
	ss_ scene_name(main_context::SceneReference ref);
	static uint32_t state_mask(const interface::VoxelFormat &f);
	bool voxel_id(voxelworld::Instance *w, const pv::Vector3DInt32 &p,
			uint32_t &id);

	// The type id alone of a state voxel_id() gave
	static uint32_t type_of(voxelworld::Instance *w, uint32_t state)
	{
		return w->get_voxel_reg()->get_format().id.get(state);
	}

	static void set_id(voxelworld::Instance *w, const pv::Vector3DInt32 &p,
			uint32_t state)
	{
		w->set_voxel(p, interface::VoxelInstance(
				state & state_mask(w->get_voxel_reg()->get_format())));
	}
	static ss_ section_key(const ss_ &scene, voxelworld::Instance *w,
			const pv::Vector3DInt32 &p);
	ss_ cell_key(const ss_ &scene, int x, int y, int z);
	bool session_room(const ss_ &key, bool take);
	bool always_keep();
	void mark(voxelworld::Instance *w, main_context::SceneReference ref,
			const pv::Vector3DInt32 &p, char origin, const ss_ &who);

	// The app's write for a player, their own dig or place: a build, or a
	// game change (build false), or with their tools on a live edit
	void player_wrote(size_t peer, int x, int y, int z, bool build)
	{
		SessionScope sc(*this, session_of_peer(peer));
		player_wrote_u(peer, x, y, z, build);
	}
	void player_wrote_u(size_t peer, int x, int y, int z, bool build);
	void save_marks();
	void load_marks();

	static ss_ jstr_at(const json::Value &a, unsigned i)
	{
		return a.at(i).is_string() ? a.at(i).as_string() : ss_();
	}

	// Each builder's discarded builds, {name: cells}
	json::Value discarded_counts()
	{
		return discarded_counts(m_discarded);
	}
	static json::Value discarded_counts(const sv_<Discarded> &l);
	static ss_ counts_text(const json::Value &n);
	void save_discarded();
	void discarded_from(const json::Value &a);
	size_t put_cells(const sv_<Discarded> &cells);
	void sort_marks(sv_<Discarded> &kept);
	void drop_marks();
	void send_discarded();
	void keep(const Peer &p, const json::Value &j,
			const std::function<void(const ss_&)> &refuse);
	void set_always_keep(Peer &p, const json::Value &j,
			const std::function<void(const ss_&)> &refuse);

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
	void publish(Peer &p, const std::function<void(const ss_&)> &refuse);
};

}
// vim: set noet ts=4 sw=4:
