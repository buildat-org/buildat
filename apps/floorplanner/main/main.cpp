// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// apps/floorplanner: the document, its validation, its save and the
// accounts. doc/plan/floorplanner_plan.md is the spec; this is [FP_DOC].
//
// The server holds the document and is its only writer. A client sends a
// batch of operations, the server applies it whole or not at all and
// broadcasts what changed. Everything a client sends is checked here
// against the schema, whatever the sender's privileges.
// [FP_IMAGE_MATERIAL] An image material's picture decoded here, off the
// engine's lock: the engine's stb_image (the fuzzed one, as a client's
// image_load_data decodes), static, as Hearth's
#define STB_IMAGE_IMPLEMENTATION
#define STB_IMAGE_STATIC
#define STBI_ONLY_PNG
#define STBI_ONLY_JPEG
#define STBI_NO_STDIO
#define STBI_MAX_DIMENSIONS 8192
#include <STB/stb_image.h>
// [FP_FURNITURE_GLB] A model file's check (glb::check()); an upload's
// parse is the child process's (start_model_job(), GLB_SANITIZE)
#include "glb.h"
#ifdef __linux__
	#include <cerrno>
	#include <fcntl.h>
	#include <signal.h>
	#include <unistd.h>
	#include <sys/prctl.h>
	#include <sys/resource.h>
	#include <sys/syscall.h>
	#include <sys/wait.h>
#endif
#include "interface/module.h"
#include "interface/server.h"
#include "interface/event.h"
#include "interface/sha256.h"
#include "interface/fs.h"
#include "interface/server_config.h"
#include "interface/os.h"
#include "interface/text_util.h"
#include "client_file/api.h"
#include "network/api.h"
#include "storage/api.h"
#include "accounts/api.h"
#include "accounts/mcp.h"
#include "core/log.h"
#include <cereal/archives/portable_binary.hpp>
#include <cereal/types/map.hpp>
#include <cereal/types/vector.hpp>
#include <deque>
#include <cereal/types/string.hpp>
#include <cereal/types/utility.hpp>
#include <map>
#include <random>
#include <sstream>
#include <fstream>
#include <functional>
#include <cmath>
#include <algorithm>
#include <ctime>
#define MODULE "main"

using interface::Event;
using storage::pack;
using storage::unpack;

namespace floorplanner {

// Kept in the save; bumped when a stored entity's meaning changes
static const int32_t SCHEMA_VERSION = 3;
static const size_t MAX_ENTITIES = 100000;
static const size_t MAX_OPS_PER_BATCH = 2000;
static const size_t MAX_STRING = 200;
static const size_t MAX_LIST = 1000;
// Plus or minus 100 km: far outside any building, far inside int32
static const int32_t MAX_COORD = 100000000;
// A voxel volume's cells run -128..127 on each axis, and it holds at most
// this many voxels
static const int32_t VOXEL_RANGE = 128;
static const size_t MAX_VOXELS = 200000;
// How many copies of the plan are kept, one made each time it is loaded
// **Backups by time** (user, 2026-09-30): a plan's backups/<unix time>,
// made when it opens changed since the last one and each hour it stays
// open and changes. All of the last hour are kept, then the oldest of each
// hour for a day, of each day for a week and of each week to BACKUP_KEEP_S:
// the oldest, since the state to go back to is the one before a change
// that came later in the same hour.
static const int64_t BACKUP_EVERY_S = 3600;
static const int64_t BACKUP_KEEP_S = 60 * 86400;

// Which of a plan's backups (their times, any order) thinning drops at
// `now`; the newest is always kept
static sv_<int64_t> backups_to_drop(sv_<int64_t> ids, int64_t now)
{
	std::sort(ids.begin(), ids.end());
	set_<ss_> buckets;
	sv_<int64_t> drop;
	for(size_t i = 0; i < ids.size(); i++){
		const int64_t age = now - ids[i];
		ss_ bucket;
		if(age < 3600)
			bucket = "a"+itos(ids[i]);
		else if(age < 86400)
			bucket = "h"+itos(ids[i] / 3600);
		else if(age < 7 * 86400)
			bucket = "d"+itos(ids[i] / 86400);
		else if(age < BACKUP_KEEP_S)
			bucket = "w"+itos(ids[i] / (7 * 86400));
		if(i + 1 < ids.size() && (bucket.empty() || buckets.count(bucket)))
			drop.push_back(ids[i]);
		else
			buckets.insert(bucket);
	}
	return drop;
}

static void check_backups_to_drop()
{
	const int64_t now = 100 * 86400;
	auto dropped = [&](const sv_<int64_t> &ids){
		sv_<int64_t> d = backups_to_drop(ids, now);
		std::sort(d.begin(), d.end());
		return d;
	};
	// The last hour all stays
	if(!dropped({now - 10, now - 20, now - 3000}).empty())
		throw Exception("backups_to_drop: dropped from the last hour");
	// Two in one hour of the day: the newer goes
	const int64_t h = now - 5 * 3600;
	const int64_t h0 = h - h % 3600;
	if(dropped({h0 + 10, h0 + 20, now}) != sv_<int64_t>{h0 + 20})
		throw Exception("backups_to_drop: kept two in an hour");
	if(!dropped({now - 2 * 3600, now - 4 * 3600, now}).empty())
		throw Exception("backups_to_drop: dropped hours apart");
	// Past the keep, all go but the newest
	if(dropped({now - BACKUP_KEEP_S - 10, now - BACKUP_KEEP_S - 20}) !=
			sv_<int64_t>{now - BACKUP_KEEP_S - 20})
		throw Exception("backups_to_drop: kept an old one");
	// Days in the week: the oldest of each
	const int64_t d = now - now % 86400;
	if(dropped({d - 2 * 86400 + 10, d - 2 * 86400 + 20, d - 3 * 86400 + 10,
			now}) != sv_<int64_t>{d - 2 * 86400 + 20})
		throw Exception("backups_to_drop: days");
}

// A backup's time as a person reads it: the server's clock, and how long
// ago, which is the same in every time zone
static ss_ backup_label(int64_t id, int64_t now)
{
	if(id < 0)
		return "older backup "+itos(-id)+" (time unknown)";
	char buf[32] = {};
	const time_t t = (time_t)id;
	struct tm tmv;
#ifdef _WIN32
	localtime_s(&tmv, &t);
#else
	localtime_r(&t, &tmv);
#endif
	strftime(buf, sizeof buf, "%Y-%m-%d %H:%M", &tmv);
	const int64_t age = std::max<int64_t>(0, now - id);
	ss_ ago = age < 3600 ? itos(age / 60)+" min" : age < 2 * 86400 ?
			itos(age / 3600)+" h" : itos(age / 86400)+" days";
	return ss_(buf)+" ("+ago+" ago)";
}
// A background image a client is sent at most
static const uint64_t MAX_IMAGE_BYTES = 20 * 1024 * 1024;
// [FP_IMAGE_MATERIAL] An image material's picture: a side at most (the
// clients decode it with image_load_data at this max_side, which also caps
// the file at its square in bytes), and image entries a plan, the
// pictures kept for them (the unused ones go when an upload is over and
// that makes it fit), and their pixels together: a client's textures, 4
// bytes a pixel and a third more for the mipmaps (85 MB here, 16
// pictures of 2048 x 2048 were 360 MB)
// simplified: picks; the user's storage (USER_BYTES) is the tighter limit
static const uint32_t MAX_MAT_IMAGE_SIDE = 2048;
static const size_t MAX_MAT_IMAGE_BYTES = 4 * 1024 * 1024;
static const size_t MAX_IMAGE_MATERIALS = 16;
static const size_t MAX_MAT_IMAGE_FILES = 2 * MAX_IMAGE_MATERIALS;
static const uint64_t MAX_MAT_IMAGE_PIXELS = 16 * 1024 * 1024;
// A plan as a file ([FP_EXPORT]): what an import may be, at most
static const size_t MAX_IMPORT_BYTES = 64 * 1024 * 1024;
static const size_t MAX_IMPORT_IMAGES = 64;
static const char *EXPORT_MAGIC = "buildat-floorplan";
// [FP_FURNITURE_GLB] A plan's furniture models' triangles together, at most
static const uint32_t MAX_PLAN_TRIS = 200000;
static const int32_t EXPORT_FORMAT = 1;

struct Entity
{
	int32_t id = 0;
	ss_ type;
	std::map<ss_, int32_t> ints;
	std::map<ss_, ss_> strs;
	std::map<ss_, sv_<int32_t>> lists;

	template<class Archive>
	void serialize(Archive &archive){
		archive(id, type, ints, strs, lists);
	}
};

// A plan as a file ([FP_EXPORT]): what the plan is, and nothing of who may
// use it -- no owner, roles or public setting
struct ExportImage
{
	ss_ name;
	ss_ data;

	template<class Archive>
	void serialize(Archive &archive){
		archive(name, data);
	}
};
struct PlanFile
{
	ss_ magic;
	int32_t format = 0;
	int32_t schema = 0;
	sv_<Entity> ents;
	// A voxel volume's definition id -> its voxels
	std::map<int32_t, std::map<int32_t, int32_t>> voxels;
	sv_<ExportImage> images;

	template<class Archive>
	void serialize(Archive &archive){
		archive(magic, format, schema, ents, voxels, images);
	}
};

// What an entity holding a reference does when the referenced one goes
enum class OnDelete {
	None,     // not a reference
	Cascade,  // the holder goes too
	Restrict, // the delete is refused
	Remove,   // a list drops the id; below min_len the holder goes
};

struct IntField {
	const char *name;
	int32_t min, max, def;
	const char *ref;    // entity type, or nullptr
	OnDelete on_delete;
	bool optional;      // a reference may be 0
	IntField(const char *name, int32_t min, int32_t max, int32_t def,
			const char *ref = nullptr, OnDelete on_delete = OnDelete::None,
			bool optional = false):
		name(name), min(min), max(max), def(def), ref(ref),
		on_delete(on_delete), optional(optional){}
};
struct StrField {
	const char *name;
	const char *def;
};
struct ListField {
	const char *name;
	const char *ref;    // entity type, or nullptr: plain numbers
	OnDelete on_delete;
	size_t min_len;
};
struct TypeSchema {
	const char *type;
	sv_<IntField> ints;
	sv_<StrField> strs;
	sv_<ListField> lists;
	bool singleton; // exists from the start; not created or deleted
	TypeSchema(const char *type, sv_<IntField> ints, sv_<StrField> strs,
			sv_<ListField> lists, bool singleton = false):
		type(type), ints(ints), strs(strs), lists(lists),
		singleton(singleton){}
};

// What a definition is. A voxel volume comes with [FP_VOXELS]. DK_SWITCH
// is retired: migrate_switches() makes old ones electrical boxes. A profile
// is an outline extruded ([FP_PROFILE]); a curtain a waved cloth hung
// across its width ([FP_CURTAIN]); a furniture piece boxes a generator
// makes of its w, h and d, by its piece ([FP_FURNITURE_PARAM]). A wall
// type a wall's structure, its core and layers ([FP_STRUCT_WALLS]), never
// placed; a slab type a room's floor or ceiling, its layers only
// ([FP_STRUCT_SLABS]), never placed. A trim a skirting's, a moulding's or
// a casing's cross-section ([FP_TRIMS]), its outline in pts as a
// profile's: x out from the face it is on, y along the face away from
// the edge it starts at (the floor, the ceiling, the opening), never
// placed.
enum DefKind { DK_BOX, DK_VOXEL, DK_OPENING, DK_DOOR, DK_WINDOW, DK_SWITCH,
	DK_STAIRS, DK_PROFILE, DK_CURTAIN, DK_FURNITURE, DK_WALLTYPE, DK_SLABTYPE,
	DK_TRIM, DK_COUNT };
// [FP_STRUCT_WALLS] A wall type's layers: lists.layers, these many ints a
// layer (side 0 inner or A, 1 outer or B; its kind, 0 extra framing, 1
// wood fibre board, 2 PE sheet, 3 plasterboard, 4 wood paneling, and
// ([FP_STRUCT_SLABS]) 5 log beams, 6 boards, 7 building paper, 8
// corrugated cardboard, 9 sawdust, 10 cellulose, 11 gravel, 12 XPS, 13
// concrete, 14 screed, 15 tiles, 16 waterproofing sheet, ([FP_STRUCT_EXTRAS])
// 17 OSB; its thickness in
// micrometres; a framed one's (extra framing, log beams) fill as the
// core's `insul`, its studs' or beams' c/c and their width along it in mm,
// the layer's thickness their depth; the other kinds 0, then a sheet's
// (wood fibre board, PE sheet, building paper, waterproofing sheet) sd in
// mm, 0 its kind's typical, then a slab type's heating in it, 0 none, 1
// an electric cable, 2 a water pipe, one layer at most), each side's from
// the core outward; a slab type's all side 0, bottom up; at most this many
// layers
static const size_t LAYER_INTS = 6;
static const size_t MAX_LAYERS = 32;
// A profile's outline: at most this many points
static const size_t MAX_PROFILE_POINTS = 200;

// [FP_ELECTRICAL] What a box is for. Every box is a junction too.
// electrical.lua's ROLE has the same numbers.
// A wall lamp box ([FP_SYMBOLS_LAMPS_3PH]) a ceiling box on a wall; a
// sensor box ([FP_SENSORS]) a sensor circuit's.
enum EBoxRole { EB_JUNCTION, EB_SWITCH, EB_OUTLET, EB_DEVICE, EB_CEILING,
	EB_EQUIPMENT, EB_BOARD, EB_THERMOSTAT, EB_CABINET, EB_WALL_LAMP, EB_SENSOR,
	EB_COUNT };
// A controller's outputs (a switch's gangs, a thermostat's one, an
// automation cabinet's contactors), each a list `controls<n>` of the loads
// it switches
// simplified: at most 24, a list each; past that, one list of (output,
// load) pairs
static const int32_t EB_OUTPUTS = 24;
static const sv_<ss_> EB_CONTROLS = []{
	sv_<ss_> v;
	for(int32_t g = 1; g <= EB_OUTPUTS; g++)
		v.push_back("controls"+itos(g));
	return v;
}();

// Material types, as the palette's `kind` field holds them. The shader and
// the client's palette editor use the same numbers.
enum MaterialKind { MK_DRYWALL, MK_WOOD, MK_STONE, MK_WALLPAPER, MK_LAMP,
	MK_GLASS, MK_METAL, MK_TILE, MK_FABRIC, MK_PLASTER, MK_PANEL, MK_IMAGE,
	MK_COUNT };

static const sv_<TypeSchema> SCHEMA = {
	{"settings", {
		{"ceiling", 1000, 10000, 2600},
		{"cut", 100, 10000, 1200},
		{"default_edit", 0, 1, 1},
		// The site and the moment the 3D view is lit for ([FP_DAYLIGHT]):
		// north in degrees clockwise from the plan view's up, the latitude,
		// the day of the year and the minute of the (solar) day, a
		// time-lapse's speed in minutes a second (0 still; -1 each viewer's
		// own clock for the hour, -2 their clock and calendar), and the
		// ground: 0 by the season, 1 green, 2 yellow, 3 snow; the sky: 0
		// clear, 1 overcast ([FP_OVERCAST])
		{"north", 0, 359, 0},
		{"latitude", -90, 90, 65},
		{"day", 1, 365, 172},
		{"minute", 0, 1439, 720},
		{"lapse", -2, 60, 0},
		{"ground", 0, 3, 0},
		{"sky", 0, 1, 0},
		// The treeline drawn on the horizon under PBR: a tree's height over
		// its distance, in tenths of a percent (75: 15 m at 200 m); 0 none
		{"treeline", 0, 500, 75},
		// [FP_GROUND_LEVELS] The ground's slope beyond the buildings per
		// side (+X, -X, +Z, -Z), tenths of a percent, rising away positive
		{"slope_px", -100, 100, 0},
		{"slope_nx", -100, 100, 0},
		{"slope_pz", -100, 100, 0},
		{"slope_nz", -100, 100, 0},
		{"grid", 1, 1000, 100}, // mm, what the plan snaps to
		// Floor to floor, where "Add a floor above" puts one ([FP_LAYOUTS])
		{"floor_step", 1000, 20000, 3000},
		// The branch point drawn as a ghost in 2D ([FP_GHOST])
		{"ghost", 0, 1, 0},
		// [FP_ELECTRICAL] A new box's mounting height by its role, mm over
		// the floor; a junction box's below the ceiling; the smallest
		// conduit a run's is sized to where it sets none
		// ([FP_CONDUIT_AUTO_SIZE]) and the largest, a run needing more warned
		// ([FP_CONDUIT_RANGE], 50 the largest standard one)
		// simplified: picks (switch and outlet as Finnish practice, the
		// rest guesses), each the user's to change in Lists, Sizes
		{"el_h_switch", 0, 10000, 1050},
		{"el_h_outlet", 0, 10000, 300},
		{"el_h_device", 0, 10000, 1050},
		{"el_h_equipment", 0, 10000, 600},
		{"el_h_board", 0, 10000, 1500},
		{"el_h_wall_lamp", 0, 10000, 1800},
		{"el_h_sensor", 0, 10000, 1500},
		{"el_h_junction", 0, 5000, 150},
		{"el_conduit_d", 5, 200, 16},
		{"el_conduit_max", 5, 200, 50},
		// The listing's cable: a slack at each box end and a waste on the
		// whole length ([FP_ELECTRICAL] stage 2)
		// simplified: picks, the user's to change in Lists, Sizes
		{"el_slack", 0, 5000, 300},
		{"el_waste", 0, 100, 10},
		// The Electrical view's look, the plan's so that a printout's is
		// part of it: a symbol unit in plan mm (0: 16 pixels on the
		// screen), the labels' text in mm, objects 0 normal 1 dim 2 faint
		// 3 hidden, walls 0-2 the same, outlines 1 grey 0 off, and the
		// labels drawn: bits 1 conductors, 2 cable, 4 circuit, 8 length,
		// 16 box height, 32 box name, 64 switch inserts, 128 the legend, 256
		// the box label ([FP_BOX_LABEL]);
		// the warnings' markers 1 on, 0 off (for a printout); the circuits
		// shown: 0 all, -1 power, -2 data, -3 sensor, n the circuit numbered n (a
		// printout a circuit)
		// simplified: picks: symbols 30 mm and text 40 mm (the user,
		// 2026-12-01: fits a busy design, still reasonably sized), the
		// dimming as before, the circuit numbers only
		{"el_sym", 0, 1000, 30},
		{"el_text", 10, 2000, 40},
		{"el_objects", 0, 3, 1},
		{"el_walls", 0, 2, 1},
		{"el_outline", 0, 1, 1},
		{"el_labels", 0, 511, 4},
		{"el_warn", 0, 1, 1},
		// [FP_BOARD_RUN_CUT] a main board's runs drawn as a stub at each
		// end with arrowheads: 1 on, 0 whole
		{"el_cut", 0, 1, 1},
		// [FP_CIRCUIT_LABELS] a circuit's wire size said once a sheet: 1
		// on, 0 on every run
		{"el_one_size", 0, 1, 1},
		// ([FP_MULTI_BOARD] 1..999 the circuits numbered so, over 1000 the
		// one circuit of id - 1000)
		{"el_circuit", -3, INT32_MAX, 0},
		// Existing parts (a renovation's): 0 drawn as the rest, 1 grey, 2
		// hidden (existing boxes and fully existing runs)
		{"el_exist", 0, 2, 1},
		// [FP_ELEC_RUNS_3D] What 3D and walking show: 0 the finished
		// install, 1 the runs (tubes, the walls see-through, no objects);
		// [FP_FRAMING_VIEW] 2 the framing (studs, joists), 3 the runs and
		// the framing
		{"el_show", 0, 3, 0},
		// [FP_ELEC_RUNS_3D_ROUTE] Circuit colours: 1 the runs' tubes in their
		// circuits' colours, 0 white
		{"el_tube_col", 0, 1, 0},
		// [FP_FRAMING_VIEW] The Electrical plan view's wall framing (studs,
		// joists, the flush boxes' install outlines): 1 shown
		{"el_framing", 0, 1, 0},
		// And Structure's 3D and walking: 1 the framing, the walls
		// see-through, no objects
		{"st_framing", 0, 1, 0},
		// [FP_HVAC_ENVELOPE] The operating conditions (Structure's
		// Conditions, conditions.lua): the climate (CLIMATES there, 0-3
		// Finnish zones I-IV, 4 Riga, 5 Warsaw, 6 Budapest, 7 Athens), the
		// design and indoor temperatures in tenths of a degree C, the
		// people and the house's moisture (g/h), its air exchange in
		// hundredths of 1/h, heat recovery %, q50 in tenths of
		// m3/(h m2), and b for a crawl space and a cold attic in
		// hundredths
		{"hv_climate", 0, 7, 0},
		{"hv_design_t", -600, 300, -260},
		{"hv_indoor", -300, 600, 210},
		{"hv_people", 0, 1000, 4},
		{"hv_moisture", 0, 100000, 375},
		{"hv_air", 0, 1000, 50},
		{"hv_recovery", 0, 95, 0},
		{"hv_q50", 0, 500, 40},
		{"hv_b_crawl", 0, 100, 90},
		{"hv_b_attic", 0, 100, 100},
		// [FP_ENERGY] The thermal bridges' psi, thousandths of W/(m K):
		// an outer corner (an inner one its negative), an outer wall at a
		// ceiling to the outside (roof), at a floor between storeys, at a
		// floor on ground and over a crawl space, round a window or door
		// (structure data 2a: D5 2018 tables 3.1-3.2, timber frame)
		{"en_psi_corner", -1000, 2000, 40},
		{"en_psi_roof", -1000, 2000, 50},
		{"en_psi_mid", -1000, 2000, 50},
		{"en_psi_ground", -1000, 2000, 100},
		{"en_psi_crawl", -1000, 2000, 60},
		{"en_psi_open", -1000, 2000, 40},
		// [FP_STRUCT_EXTRAS] Structure's Quantities: the waste added, %
		{"qt_waste", 0, 100, 10},
	}, {}, {}, true},
	// A floor or a building placed in the world ([FP_LAYOUTS]): its own
	// coordinates turned by yaw (millidegrees) and moved to x, y, z. The
	// layouts of one group are one building.
	{"layout", {
		{"x", -MAX_COORD, MAX_COORD, 0},
		{"y", -MAX_COORD, MAX_COORD, 0},
		{"z", -MAX_COORD, MAX_COORD, 0},
		{"yaw", 0, 359999, 0},
		// The foundation under a building's lowest floor when it is above
		// the ground (user); 0 the plain grey
		{"mat_foundation", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		// [FP_FACADE] The building's facade: a wall face with no material
		// of its own (0) is in it; the group's lowest floor with one holds
		// it (editor.lua M.facade_of); 0 none
		{"mat_facade", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		// [FP_ELECTRICAL] Whether its floors and ceilings have a cavity
		// boxes and runs may go in; a room may say otherwise
		// simplified: picks, a ceiling with one and a floor (a slab)
		// without
		{"cavity_floor", 0, 1, 0},
		{"cavity_ceiling", 0, 1, 1},
		// [FP_GROUND_LEVELS] The ground's absolute Y round the building at
		// its box's corners -X-Z, +X-Z, +X+Z, -X+Z; held as the facade is
		// (client ground.lua M.ground_of); 0 the flat ground of before
		{"ground_nn", -MAX_COORD, MAX_COORD, 0},
		{"ground_pn", -MAX_COORD, MAX_COORD, 0},
		{"ground_pp", -MAX_COORD, MAX_COORD, 0},
		{"ground_np", -MAX_COORD, MAX_COORD, 0},
		// [FP_FACADE_DROP] The foundation's top this many mm below the
		// lowest floor, the outer walls' outside faces down to it; held as
		// the ground's corners are; 0 the floor's level
		{"foundation_drop", 0, 5000, 0},
	}, {
		{"name", "Ground floor"},
		{"group", "Building"},
	}, {}},
	// Walls and rooms are their nodes' layout's
	// simplified: nothing checks that a wall's or a room's nodes are in one
	// layout; the client only joins nodes of the one it edits
	{"node", {
		{"layout", 1, INT32_MAX, 0, "layout", OnDelete::Restrict},
		{"x", -MAX_COORD, MAX_COORD, 0},
		{"z", -MAX_COORD, MAX_COORD, 0},
	}, {}, {}},
	{"wall", {
		{"a", 1, INT32_MAX, 0, "node", OnDelete::Cascade},
		{"b", 1, INT32_MAX, 0, "node", OnDelete::Cascade},
		{"thickness", 1, 2000, 120},
		{"justify", 0, 3, 0},     // 0 centered, 1 left, 2 right of a->b, 3 custom
		{"shift", -10000, 10000, 0}, // custom: the middle, mm left of a->b
		{"height", 0, 20000, 0},  // 0: full height
		{"hang", 0, 1, 0},        // 1: from the ceiling down
		{"mat_left", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_right", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_core", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		// [FP_ELECTRICAL] An installable cavity: flush boxes and runs may
		// go in it (a framed wall one may not cut into has none)
		{"cavity", 0, 1, 1},
		// [FP_SKIRTING] Each face's skirting and moulding as its room's
		// but none (1) or in its own material (0: the room's); a field
		// per face, so two editing the two faces at once both hold
		{"skirt_none_left", 0, 1, 0},
		{"skirt_none_right", 0, 1, 0},
		{"mould_none_left", 0, 1, 0},
		{"mould_none_right", 0, 1, 0},
		{"mat_skirt_left", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_skirt_right", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_mould_left", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_mould_right", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		// [FP_TRIMS] and a face's own trim (0: the room's)
		{"skirt_trim_left", 0, INT32_MAX, 0, "definition", OnDelete::Restrict, true},
		{"skirt_trim_right", 0, INT32_MAX, 0, "definition", OnDelete::Restrict, true},
		{"mould_trim_left", 0, INT32_MAX, 0, "definition", OnDelete::Restrict, true},
		{"mould_trim_right", 0, INT32_MAX, 0, "definition", OnDelete::Restrict, true},
		// [FP_STRUCT_WALLS] Its structure: a wall type (0 undefined, its
		// thickness above then), whose thickness is then the wall's; flip
		// 1: the type's inner (A) side on its right of a->b
		{"structure", 0, INT32_MAX, 0, "definition", OnDelete::Restrict, true},
		{"structure_flip", 0, 1, 0},
		// [FP_FRAMING_VIEW] Its studs (a framed type's, framing.lua) laid
		// out from its a end (frame_end 0) or its b end (1), their c/c grid
		// moved frame_off mm away from that end; a double framing's second
		// row (side B's) frame_off2 mm further, 0 half the c/c (staggered;
		// the c/c itself lines the rows up)
		{"frame_end", 0, 1, 0},
		{"frame_off", -10000, 10000, 0},
		{"frame_off2", -10000, 10000, 0},
		// [FP_FRAMING_ENDS] The framing's ends this far in from the drawn
		// ends (its nodes a and b), mm (negative: out past them), 0 where
		// the joins leave the core's end; the core's end studs, plates and
		// the c/c grid's start with them. Two that leave no room for the
		// end studs: no framing
		{"frame_inset_a", -10000, 10000, 0},
		{"frame_inset_b", -10000, 10000, 0},
	}, {}, {}},
	{"room", {
		{"mat_floor", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_ceiling", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"ceiling", 0, 10000, 0}, // 0: the plan's
		// [FP_ELECTRICAL] 0 the layout's cavity, 1 one, 2 none
		{"cavity_floor", 0, 2, 0},
		{"cavity_ceiling", 0, 2, 0},
		// [FP_SKIRTING] A skirting board along its walls' faces on the
		// floor and a moulding under the ceiling, h high and d deep (h 0:
		// none); the faces may say otherwise (the wall's skirt_none_left...)
		{"skirt_h", 0, 1000, 0},
		{"skirt_d", 1, 200, 15},
		{"mat_skirt", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mould_h", 0, 1000, 0},
		{"mould_d", 1, 300, 30},
		{"mat_mould", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		// [FP_TRIMS] Their cross-sections, trims (0: a box h x d)
		{"skirt_trim", 0, INT32_MAX, 0, "definition", OnDelete::Restrict, true},
		{"mould_trim", 0, INT32_MAX, 0, "definition", OnDelete::Restrict, true},
		// [FP_STRUCT_SLABS] Its floor's and its ceiling's slab types, 0
		// undefined
		{"floor_type", 0, INT32_MAX, 0, "definition", OnDelete::Restrict, true},
		{"ceiling_type", 0, INT32_MAX, 0, "definition", OnDelete::Restrict, true},
		// [FP_HVAC_ENVELOPE] Its own conditions: temperature 0 the plan's,
		// 1 hv_temp (tenths of a degree C), 2 unheated; moisture g/h and
		// air flow l/s, -1 its share of the house's; the moisture guard:
		// kept warm enough for RH under hv_guard %, 0 off
		{"hv_heat", 0, 2, 0},
		{"hv_temp", -300, 600, 210},
		{"hv_moist", -1, 100000, -1},
		{"hv_flow", -1, 100000, -1},
		{"hv_guard", 0, 100, 0},
		// [FP_FRAMING_VIEW] Its ceiling type's framing's joists along x (0)
		// or z (1), their c/c grid moved joist_off mm from the room's -z or
		// -x edge
		{"joist_dir", 0, 1, 0},
		{"joist_off", -10000, 10000, 0},
	}, {
		{"name", "room"},
	}, {
		{"nodes", "node", OnDelete::Remove, 3},
	}},
	// The shape a set of instances share; see DefKind. A box is w by h by
	// d; an opening, a door and a window are w wide and h high, with trim
	// round them on both faces
	{"definition", {
		{"kind", 0, DK_COUNT - 1, DK_BOX},
		{"w", 1, 100000, 600},
		{"h", 1, 20000, 750},
		{"d", 1, 100000, 600},
		{"trim", 0, 500, 70},
		{"trim_depth", 0, 200, 15},
		// [FP_WINDOWS_FI] A window's: its frame this deep, its room face
		// this far in from the room's wall face; a window board this thick
		// on the room side (0: none) and the trim on the other face. The
		// room face's trim (trim, trim_depth) is on the sides and head only,
		// a sloped flashing under the window outside.
		{"frame_depth", 20, 1000, 170},
		{"inset", 0, 1000, 0},
		{"sill_board", 0, 100, 0},
		{"trim_out", 0, 500, 95},
		{"trim_out_depth", 0, 200, 22},
		// [FP_TRIMS] The trim's and the outer trim's cross-sections, trims
		// (0: boxes trim x trim_depth, trim_out x trim_out_depth)
		{"trim_prof", 0, INT32_MAX, 0, "definition", OnDelete::Restrict, true},
		{"trim_out_prof", 0, INT32_MAX, 0, "definition", OnDelete::Restrict, true},
		{"leaf", 0, 2, 0},       // door: single, double; window: fixed, casement, double casement
		{"glazed", 0, 1, 0},     // door: a glass pane in each leaf (user)
		{"measure", 0, 1, 0},    // window: w, h and sill read as the frame's, or the glass's (user)
		// [FP_FRAMING_ENDS] A door's or a window's install gap, mm: the wall
		// framing's rough opening this far off its frame (w x h) at the
		// sides, above and under a window (framing.lua); 0 tight
		{"install_gap", 0, 200, 10},
		{"voxel_size", 1, 1000, 50}, // a voxel volume's, mm
		// Stairs: w wide, rising h over their depth d along +Z in this
		// many equal steps
		{"steps", 1, 200, 15},
		// [FP_CURTAIN] A curtain: w across, h down, d its folds' depth
		// peak to peak; the folds' wave length, each side's stack when
		// open (0: 15 % of w) and the tie-back's height from its bottom
		// (0: a third of h)
		{"wave", 20, 10000, 250},
		{"stack", 0, 100000, 0},
		{"tie", 0, 20000, 0},
		// [FP_FURNITURE_PARAM] A furniture piece's generator: 0 sofa, 1
		// table, 2 chair, 3 bed, 4 wardrobe, 5 shelf, 6 desk, 7 kitchen
		// counter, 8 WC, 9 bath (geom.lua furniture)
		{"piece", 0, 9, 0},
		// [FP_ROUND_SHAPES] A box's form: 0 a box, 1 a cylinder (upright,
		// its footprint an ellipse w by d, h high), 2 a sphere (an
		// ellipsoid w by h by d)
		{"round", 0, 2, 0},
		// [FP_FURNITURE_GLB] An imported model's licence: 0 the uploader has
		// the right, 1 CC0, 2 CC-BY (by `author`)
		{"licence", 0, 2, 0},
		// [FP_STRUCT_WALLS] A wall type's core: 0 timber framed, 1 steel
		// framed, 2 brick, 3 logs; core_w its width across the wall; a
		// framed one's studs at cc, stud_w across the wall (under core_w:
		// double framing; over it refused) by stud_h, the insulation between
		// them (0 none, 1 mineral wool, 2 cellulose, 3 EPS, 4 XPS, 5 closed
		// cell spray foam, 6 open cell spray foam), a steel stud's sheet
		// steel_t micrometres thick; brick's material (0 clay brick, 1
		// lightweight AAC block, 2 sand-lime brick, 3 concrete block) and a
		// cavity in the middle (0 solid, under core_w), filled with insul.
		// Its layers in lists.layers (LAYER_INTS). (insul 7 sawdust,
		// [FP_STRUCT_SLABS])
		{"core", 0, 3, 0},
		{"core_w", 10, 2000, 148},
		{"cc", 100, 2000, 600},
		{"stud_w", 10, 2000, 148},
		{"stud_h", 10, 500, 48},
		{"insul", 0, 7, 1},
		{"steel_t", 300, 5000, 1000},
		{"brick", 0, 3, 0},
		{"core_cavity", 0, 1000, 0},
		// [FP_STRUCT_SLABS] A slab type's: what is beyond it (0 ground, 1
		// crawl space, 2 cold attic, 3 roof directly, 4 heated room, 5
		// unheated room); its heating layer's temperature, C
		{"beyond", 0, 5, 1},
		{"heat_t", 0, 60, 27},
		// [FP_ENERGY] A window's or a door's U, hundredths of W/(m2 K)
		// (the new-building reference 1.0 for both, [FP_STRUCTURE_Q] E1),
		// and a window's glazing's perpendicular g ([D5-2018] table 5.1; 0.55 a
		// low-E insulating glass and a separate pane, the U 1.0 one), hundredths
		{"u_value", 1, 1000, 100},
		{"g_value", 0, 100, 55},
		{"mat", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_leaf", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_glass", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		// [FP_DOOR_SIDES] A door's leaf's back (0: as its front, mat_leaf),
		// a door's and a window's trim on its front and its back (0: the
		// frame's, mat). The front is the face the leaf swings to.
		{"mat_leaf_back", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_trim", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_trim_back", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		// [FP_WINDOWS_FI] A window's flashing (0: the frame's, mat)
		{"mat_flashing", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
	}, {
		// [FP_FURNITURE_GLB] A furniture piece's model, drawn in place of
		// its piece's boxes filling w, h, d: one of the plan's images/ by
		// model_file_name(), as "fp:model" stored it, or ""; who made it
		{"model", ""},
		{"author", ""},
		// [FP_STRUCT_WALLS] A wall type's name
		{"name", ""},
	}, {
		// [FP_PROFILE] A profile's outline: x, y pairs in mm in its own
		// frame (x across, y up, its instance's origin at 0, 0), closed,
		// extruded d along its z about 0; w and h follow its extent
		{"pts", nullptr, OnDelete::None, 0},
		{"layers", nullptr, OnDelete::None, 0},
	}},
	// A definition placed: yaw in millidegrees, pitch and roll in quarter
	// turns, and its height from the floor up or the ceiling down
	{"instance", {
		{"def", 1, INT32_MAX, 0, "definition", OnDelete::Cascade},
		{"layout", 1, INT32_MAX, 0, "layout", OnDelete::Restrict},
		{"x", -MAX_COORD, MAX_COORD, 0},
		{"z", -MAX_COORD, MAX_COORD, 0},
		{"yaw", 0, 359999, 0},
		{"pitch", 0, 3, 0},
		{"roll", 0, 3, 0},
		{"align", 0, 1, 0},       // 1: from the ceiling down
		// (negative: below the floor, the ground there, [FP_GROUND_LEVELS])
		{"offset", -20000, 20000, 0},
		// Hosted in a wall: its centre this far along from the wall's a
		// end, its bottom sill above the floor. The position and yaw above
		// are then the wall's.
		{"host", 0, INT32_MAX, 0, "wall", OnDelete::Cascade, true},
		{"along", -MAX_COORD, MAX_COORD, 0},
		{"sill", 0, 20000, 0},
		{"flip", 0, 3, 0},        // bit 0: hinge on the other jamb; 1: swing
		// Thousandths of a right angle, to 170 degrees (user: past fully
		// open, which is 1000); the unit is kept so saved plans mean what
		// they did
		{"open", 0, 1889, 0},
		{"on", 0, 1, 1},          // a lamp's
		{"blinds", 0, 1000, 0},   // a window's blind, thousandths down
		{"drape", 0, 2, 0},       // a curtain's: closed, slid open, tied back
	}, {}, {}},
	// **The electrical design** ([FP_ELECTRICAL]). A box: on a wall, `along`
	// it from its a end on its left (side 0) or right face, `height` over
	// the floor; or with no wall on the ceiling at x, z. Flush or surface.
	// What it is for by EBoxRole; a board is a box too, which its circuits
	// and their runs start from. An outlet box holds `count` outlets of one
	// kind; a switch box `gangs` switches, each with the loads it controls,
	// a cabinet `gangs` contactors. Each output's combine mode for the
	// loads it shares with others (`mode` by output: 0 the default, 1
	// 2-way, 2 parallel, 3 series) and its place in a series (`order`, 0
	// none). exist 1: already there (a renovation's), off the listing. A
	// load's box's `lamps` (ceiling, device, equipment, power outlet): the
	// lamp objects it feeds, which walking's use key on a switch
	// controlling it turns ([FP_LIGHTS_ELEC], [FP_LAMP_BOXES]), circuits or
	// not.
	// unchecked 1 ([FP_EL_UNCHECKED]): out of its own rules (a flush box's
	// cavity) and its circuits' rules about their boxes, warning of nothing.
	// unchecked_mech 1 ([FP_EL_UNCHECKED_MECH]): no warnings of its framing
	// (on a stud or joist, deeper than the cavity), its others kept.
	{"ebox", {
		{"layout", 1, INT32_MAX, 0, "layout", OnDelete::Restrict},
		{"wall", 0, INT32_MAX, 0, "wall", OnDelete::Cascade, true},
		{"along", -MAX_COORD, MAX_COORD, 0},
		{"side", 0, 1, 0},
		{"height", 0, 20000, 0},
		{"x", -MAX_COORD, MAX_COORD, 0},
		{"z", -MAX_COORD, MAX_COORD, 0},
		{"surface", 0, 1, 0},
		{"role", 0, EB_COUNT - 1, EB_JUNCTION},
		// 0 Schuko, 1 RJ45, 2 3-phase (5-pin: L1 L2 L3 N PE)
		{"outlet", 0, 2, 0},
		// [FP_SENSORS] a sensor box's: 0 temperature, 1 humidity, 2
		// presence, 3 door contact, 4 other; its signal: 0 on a bus, 1
		// resistive (NTC), 2 4-20 mA, 3 voltage outputs (`count` of them)
		{"sensor", 0, 4, 0},
		{"signal", 0, 3, 0},
		{"count", 1, 8, 1},        // an outlet box's sockets, a sensor's outputs
		{"gangs", 1, EB_OUTPUTS, 1},
		{"fuse", 1, 1000, 25},     // a board's main fuse, A
		// Its cuboid in 3D: wide along its wall (a ceiling box's along x),
		// high up it (along z), deep out of its face; 0 its role's
		// (electrical.lua's box_size). Its material, 0 white plastic.
		{"size_w", 0, 5000, 0},
		{"size_h", 0, 5000, 0},
		{"size_d", 0, 5000, 0},
		{"mat", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"exist", 0, 1, 0},
		// Off the walls: 0 on the ceiling, 1 in the attic, 2 in the crawl space
		{"place", 0, 2, 0},
		{"unchecked", 0, 1, 0},
		{"unchecked_mech", 0, 1, 0},
		// [FP_LAMP_SYM_CHOICE] A ceiling or wall lamp box's symbol: 0 the
		// lamp point (kruunu-, seinävalopiste), 1 the lamp (valaisin)
		{"lamp_sym", 0, 1, 0},
		// [FP_CABINET_MAINS] An automation cabinet's: 1 mains powered, a
		// 1-phase load as a socket outlet is (PE, N and L to it)
		{"mains", 0, 1, 0},
		// [FP_MULTI_BOARD] A board's number, the "<board>.<circuit>" of its
		// circuits' labels where its building has more boards
		{"number", 1, 999, 1},
		// [FP_FRAMING_VIEW] A flush box's install size: wide along its wall
		// (a ceiling box's along x), high (along z), deep from the face in,
		// mm; 0 the defaults 70, 70, 47 (framing.lua). A surface box's unused.
		{"install_w", 0, 1000, 0},
		{"install_h", 0, 1000, 0},
		{"install_d", 0, 1000, 0},
	}, {
		{"name", ""},              // a board's, an equipment box's name
		// [FP_BOX_LABEL] What is written in it (K1), the electrical view's
		// "<circuits>-<label>"
		{"label", ""},
		// [FP_EL_SIGNAL_NAMES] A controller's kept signal names, one an
		// output between commas as a circuit's `wires`; empty automatic
		{"signals", ""},
		// [FP_EQUIP_CODE] An equipment box's letter code drawn in its
		// symbol ("PK" a washing machine), up to 2 characters
		{"code", ""},
		// [FP_MULTI_BOARD] A board's notes, lines (its feeder, its circuits)
		{"notes", ""},
	}, []{
		sv_<ListField> l;
		for(const ss_ &n : EB_CONTROLS)
			l.push_back({n.c_str(), "ebox", OnDelete::Remove, 0});
		l.push_back({"mode", nullptr, OnDelete::None, 0});
		l.push_back({"order", nullptr, OnDelete::None, 0});
		l.push_back({"lamps", "instance", OnDelete::Remove, 0});
		// [FP_MULTI_BOARD] A board's supply: none a peer board, else the
		// circuit feeding it (a sub board); [FP_CABINET_MAINS] a mains
		// powered cabinet's: the power circuit it is a load on, none the
		// lowest-numbered of those with a run to it
		l.push_back({"supply", "circuit", OnDelete::Remove, 0});
		return l;
	}()},
	// A final circuit: its board and number there, power (0), data or
	// sensor ([FP_SENSORS]), its
	// conductors (bits PE 1, N 2, L1 4, L2 8, L3 16, and `wires`, custom
	// names between commas), its fuse in A, its cross section (1 1.5 mm2,
	// 2 2.5, 3 6.0, 4 CAT5E; a sensor circuit's cable 4, 5 J-Y(St)Y
	// 2x2x0.8, 6 alarm 4x0.22+2x0.5, 7-9 300/500 V instrumentation 1, 2, 4
	// pairs, 10-12 the same screened, 13 KNX bus cable: electrical.lua's SECTIONS) and
	// whether its runs are in conduit
	{"circuit", {
		{"board", 1, INT32_MAX, 0, "ebox", OnDelete::Cascade},
		{"number", 1, 999, 1},
		{"kind", 0, 2, 0},
		{"cond", 0, 31, 7},
		{"fuse", 1, 1000, 10},
		{"section", 1, 13, 1},
		// simplified: a pick, cable (MMJ) in a cavity as in most framed
		// houses
		{"conduit", 0, 1, 0},
	}, {
		{"name", ""},
		{"wires", ""},
	}, {}},
	// A run of a circuit between two boxes (one may be its board), through
	// `pts` (x, z pairs in a's layout) drawn by hand. Its route: 0 in a
	// wall's cavity, 1 the floor's, 2 the ceiling's, 3 on a wall's surface,
	// 4 on the ceiling's. conduit 0 the circuit's, 1 in one, 2 not, of
	// conduit_d mm (0 sized by its contents); cable 0 by its conductors, 1
	// ML, 2 MMJ, 3 MCMK, 4 CAT5E (a sensor run's 4-13 its signal cable, a data
	// run's 4 only, as a circuit's section); section 0 the circuit's, else as its;
	// elev the height over the floor a wall route runs at, 0 the higher box's. b in
	// another layout: a riser between the floors. What of it is already
	// there (a renovation's): exist_conduit 1 its conduit (it is then in
	// one, and may go where no cavity is installable: the building's own
	// in a floor that cannot be opened); `exist` its conductors, by their
	// names in electrical.lua's notation between commas ("PE,N,L1").
	// unchecked 1 ([FP_EL_UNCHECKED]): out of the route and circuit rules
	// (its circuit checked as if it were not there), warning of nothing;
	// what a run is stays checked (two boxes, its points, references).
	{"erun", {
		{"circuit", 1, INT32_MAX, 0, "circuit", OnDelete::Cascade},
		{"a", 1, INT32_MAX, 0, "ebox", OnDelete::Cascade},
		{"b", 1, INT32_MAX, 0, "ebox", OnDelete::Cascade},
		{"route", 0, 4, 0},
		{"conduit", 0, 2, 0},
		{"conduit_d", 0, 200, 0},
		{"cable", 0, 13, 0},
		{"section", 0, 4, 0},
		{"elev", 0, 20000, 0},
		{"exist_conduit", 0, 1, 0},
		{"unchecked", 0, 1, 0},
	}, {
		{"exist", ""},
	}, {
		{"pts", nullptr, OnDelete::None, 0},
	}},
	// One material: its type, its own colour, the paint over it, and the
	// knobs of its type. See Palette.glsl for what each does.
	// A picture under the plan, an existing floor plan to trace: one of the
	// save's images/, its middle at x, z, scale mm per 1000 pixels
	{"image", {
		{"layout", 1, INT32_MAX, 0, "layout", OnDelete::Restrict},
		{"x", -MAX_COORD, MAX_COORD, 0},
		{"z", -MAX_COORD, MAX_COORD, 0},
		{"yaw", 0, 359999, 0},
		{"scale", 1, 10000000, 10000},
		{"opacity", 0, 1000, 600},
		{"locked", 0, 1, 0},
		{"show3d", 0, 1, 0},
	}, {
		{"file", ""},
	}, {}},
	// **A saved viewpoint** (user, 2026-10-01): a camera fixed where it was,
	// to see the plan again from the same place -- the free 3D camera's or
	// a walker's eyes (walk 1), at x, y, z mm in its layout's frame,
	// looking yaw and pitch (millidegrees) with a vertical field of view of
	// fov degrees; and the day and minute it was saved at, which it puts
	// the light at when recall is 1
	{"viewport", {
		{"layout", 1, INT32_MAX, 0, "layout", OnDelete::Cascade},
		{"x", -MAX_COORD, MAX_COORD, 0},
		{"y", -MAX_COORD, MAX_COORD, 0},
		{"z", -MAX_COORD, MAX_COORD, 0},
		{"yaw", -1000000, 1000000, 0},
		{"pitch", -90000, 90000, 0},
		{"walk", 0, 1, 0},
		{"fov", 1, 179, 60},
		{"day", 1, 365, 172},
		{"minute", 0, 1439, 720},
		{"recall", 0, 1, 1},
	}, {
		{"name", "Viewport"},
	}, {}},
	// [FP_ROOF_PARTS] A roof part over its layout (the building's top
	// floor): the rectangle x0, z0 to x1, z1 (the eaves' and gables' wall
	// lines), shape 0 gable 1 shed, pitch in degrees (0 flat), the ridge
	// (a shed's slope) along axis 0 X 1 Z, a shed's high side 0 the low
	// coordinate's 1 the high one's, the eaves' height (0 the plan's
	// ceiling), the overhang past the rectangle, the thickness; 0 mat the
	// plain grey. Overlapping parts simply intersect.
	{"roof", {
		{"layout", 1, INT32_MAX, 0, "layout", OnDelete::Cascade},
		{"x0", -MAX_COORD, MAX_COORD, 0},
		{"z0", -MAX_COORD, MAX_COORD, 0},
		{"x1", -MAX_COORD, MAX_COORD, 0},
		{"z1", -MAX_COORD, MAX_COORD, 0},
		{"shape", 0, 1, 0},
		{"pitch", 0, 60, 30},
		{"axis", 0, 1, 0},
		{"high", 0, 1, 0},
		{"overhang", 0, 5000, 500},
		{"eave", 0, 20000, 0},
		{"mat", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"thickness", 10, 2000, 250},
		// [FP_ROOF_EAVE_CUT] the vertical faces' and the downward ones'; 0
		// the mat's
		{"mat_side", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_bottom", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
	}, {}, {}},
	// **Objects that move as one** ([FP_OBJ_GROUPS]): free instances (not
	// in a wall) of one layout, each in one group at most. Deleting it
	// ungroups; one left alone is no group, so it goes.
	// simplified: no groups in groups
	{"objgroup", {}, {}, {
		{"members", "instance", OnDelete::Remove, 2},
	}},
	{"palette", {
		{"kind", 0, MK_COUNT - 1, MK_DRYWALL},
		{"base", 0, 0xffffff, 0xe8e4dc},
		{"color", 0, 0xffffff, 0xffffff},
		{"finish", 0, 2, 0},       // 0 over its colour, 1 undercoat, 2 stain
		{"opacity", 0, 1000, 500}, // a stain's, and glass's
		{"color2", 0, 0xffffff, 0x404040}, // veins, pattern, grout
		{"roughness", 0, 1000, 800},
		{"specular", 0, 1000, 100},
		{"reflect", 0, 1000, 0},
		{"scale", 1, 60000, 200},  // mm
		{"seed", 0, 65535, 0},
		{"axis", 0, 2, 0},         // wood's grain: x, y, z
		{"stagger", 0, 1, 0},      // tiles
		{"grout", 0, 100, 3},      // mm
		{"temperature", 1000, 12000, 2700}, // a lamp's, in kelvin
		{"brightness", 0, 10000, 1000}, // a lamp's, 0.1 %: 100 % beside the sun
		{"speckle", 0, 1000, 300}, // plaster
		{"angle", 0, 179, 0},      // paneling's boards, 0 horizontal, 90 vertical
		{"contrast", 0, 3000, 1000}, // wood's grain, 1000 as it always was
		// Paneling's: rough sawn 0 to lacquered 1000, its seams' groove in
		// tenths of a mm, and how hand made it looks, to a log wall
		{"polish", 0, 1000, 500},
		{"gap_depth", 0, 3000, 15},
		{"gap_width", 0, 6000, 60},
		{"handmade", 0, 1000, 0},
		// [FP_GLASS_FROST] Glass's, %: in an object group with lamps lit,
		// it glows this much of their own glow
		{"frost", 0, 100, 0},
		// [FP_IMAGE_MATERIAL] An image's: the tile's width is `scale` mm
		// (its height by the picture's aspect), moved right and up by the
		// offset in mm; the picture's size in pixels as its upload said
		// (for reading only: it is drawn by its own)
		{"offset_x", -100000, 100000, 0},
		{"offset_y", -100000, 100000, 0},
		{"img_w", 0, (int32_t)MAX_MAT_IMAGE_SIDE, 0},
		{"img_h", 0, (int32_t)MAX_MAT_IMAGE_SIDE, 0},
	}, {
		{"name", "material"},
		// [FP_SAMPLE_FIT]'s samples: "rrggbb name" each, ';' between
		{"samples", ""},
		// [FP_IMAGE_MATERIAL] An image's picture: one of the plan's images/
		// by material_image_name(), as "fp:image" stored it
		{"image", ""},
	}, {}},
};

static const TypeSchema* find_schema(const ss_ &type)
{
	for(const TypeSchema &s : SCHEMA)
		if(type == s.type)
			return &s;
	return nullptr;
}

// A settings entity from before the Electrical view's el_sym and el_text
// (0.7.117) drawn as it was then, 0 (auto) and 100 mm, not with today's
// defaults: whether it was one
static bool old_el_look(Entity &e)
{
	if(e.type != "settings" || e.ints.count("el_sym"))
		return false;
	e.ints["el_sym"] = 0;
	e.ints.emplace("el_text", 100);
	return true;
}

static Entity make_default(const TypeSchema &s)
{
	Entity e;
	e.type = s.type;
	for(const IntField &f : s.ints)
		e.ints[f.name] = f.def;
	for(const StrField &f : s.strs)
		e.strs[f.name] = f.def;
	for(const ListField &f : s.lists)
		e.lists[f.name] = {};
	return e;
}

// [FP_LIGHTS_ELEC] The old Switch objects into the electrical model,
// at load and at import: each instance of a DK_SWITCH definition becomes
// a one-gang switch box where it was (its wall's face at its middle's
// height, or unhosted at its x, z), and each lamp in some switch's list
// one ceiling box at the lamp, linked to it, which the gangs control. Two
// switches of the same lamps so make one 2-way group; lists that share
// only some lamps share those lamps' boxes, so each switch still switches
// its own lamps. The switches and their definitions go. lamps: each
// instance's old `lamps` list (the schema no longer has it). Returns the
// ids made, changed or deleted.
// simplified: surface boxes (an old switch knew no cavity); a voxel
// lamp's box at its origin, not its middle
static set_<int32_t> migrate_switches(std::map<int32_t, Entity> &ents,
		const std::map<int32_t, sv_<int32_t>> &lamps, int32_t &next_id)
{
	auto get = [](const Entity &e, const char *k){
		auto it = e.ints.find(k);
		return it == e.ints.end() ? 0 : it->second;
	};
	set_<int32_t> defs, touched;
	for(auto &p : ents)
		if(p.second.type == "definition" && get(p.second, "kind") == DK_SWITCH)
			defs.insert(p.first);
	if(defs.empty())
		return touched;
	sv_<int32_t> switches;
	for(auto &p : ents)
		if(p.second.type == "instance" && defs.count(get(p.second, "def")))
			switches.push_back(p.first);
	const TypeSchema &ebox = *find_schema("ebox");
	std::map<int32_t, int32_t> box_of; // a lamp's ceiling box
	for(int32_t id : switches){
		const Entity s = ents[id];
		Entity b = make_default(ebox);
		b.id = next_id++;
		b.ints["role"] = EB_SWITCH;
		b.ints["surface"] = 1;
		b.ints["layout"] = get(s, "layout");
		auto w = ents.find(get(s, "host"));
		if(get(s, "host") && w != ents.end() && w->second.type == "wall"){
			b.ints["wall"] = w->first;
			b.ints["along"] = get(s, "along");
			b.ints["side"] = get(s, "flip") & 1;
			b.ints["height"] = get(s, "sill") + get(ents[get(s, "def")], "h") / 2;
			auto a = ents.find(get(w->second, "a"));
			if(a != ents.end())
				b.ints["layout"] = get(a->second, "layout");
		} else {
			b.ints["x"] = get(s, "x");
			b.ints["z"] = get(s, "z");
		}
		auto l = lamps.find(id);
		for(int32_t lamp : l == lamps.end() ? sv_<int32_t>() : l->second){
			auto li = ents.find(lamp);
			if(li == ents.end() || li->second.type != "instance" ||
					defs.count(get(li->second, "def")))
				continue;
			auto c = box_of.find(lamp);
			if(c == box_of.end()){
				Entity cb = make_default(ebox);
				cb.id = next_id++;
				cb.ints["role"] = EB_CEILING;
				cb.ints["surface"] = 1;
				cb.ints["layout"] = get(li->second, "layout");
				cb.ints["x"] = get(li->second, "x");
				cb.ints["z"] = get(li->second, "z");
				cb.lists["lamps"] = {lamp};
				ents[cb.id] = cb;
				touched.insert(cb.id);
				c = box_of.emplace(lamp, cb.id).first;
			}
			sv_<int32_t> &ctl = b.lists["controls1"];
			if(std::find(ctl.begin(), ctl.end(), c->second) == ctl.end())
				ctl.push_back(c->second);
		}
		ents[b.id] = b;
		ents.erase(id);
		touched.insert(b.id);
		touched.insert(id);
	}
	for(int32_t id : defs){
		ents.erase(id);
		touched.insert(id);
	}
	return touched;
}

static bool valid_text(const ss_ &s)
{
	for(unsigned char c : s)
		if(c < 0x20 || c == 0x7f)
			return false;
	return true;
}

static bool model_file_name(const ss_ &name);

// A picture's file name in a plan's images/: a PNG or JPEG by its
// extension, one name and no path, not hidden; or a model's
// (model_file_name())
static bool valid_image_name(const ss_ &name)
{
	if(model_file_name(name))
		return true;
	if(name.empty() || name.size() > 100 || !valid_text(name) ||
			name.find('/') != ss_::npos || name.find('\\') != ss_::npos ||
			name[0] == '.')
		return false;
	ss_ lower = name;
	for(char &c : lower)
		c = tolower(c);
	namespace fs = interface::fs;
	return fs::check_file_extension(lower.c_str(), "png") ||
			fs::check_file_extension(lower.c_str(), "jpg") ||
			fs::check_file_extension(lower.c_str(), "jpeg");
}

// Whether the bytes are what the name says: a PNG's or a JPEG's signature
static bool image_matches_name(const ss_ &name, const ss_ &data)
{
	// (a model's is checked as one: model_refusal())
	if(model_file_name(name))
		return true;
	ss_ lower = name;
	for(char &c : lower)
		c = tolower(c);
	if(interface::fs::check_file_extension(lower.c_str(), "png"))
		return data.compare(0, 8, "\x89PNG\r\n\x1a\n") == 0;
	return data.size() >= 3 && (unsigned char)data[0] == 0xff &&
			(unsigned char)data[1] == 0xd8 && (unsigned char)data[2] == 0xff;
}

// [FP_IMAGE_MATERIAL] An image material's picture in images/: "m_", 16 hex
// digits of its bytes' hash and .png or .jpg. Not a picture to trace over,
// and not served to every client as those are: only to those in its plan
// (Module::send_material_images)
static bool material_image_name(const ss_ &name)
{
	if(name.size() != 22 || name.compare(0, 2, "m_") != 0 ||
			(name.compare(18, 4, ".png") != 0 && name.compare(18, 4, ".jpg") != 0))
		return false;
	for(size_t i = 2; i < 18; i++)
		if(!isdigit((unsigned char)name[i]) && (name[i] < 'a' || name[i] > 'f'))
			return false;
	return true;
}

// [FP_FURNITURE_GLB] A furniture model in images/: "g_", 16 hex digits of
// its bytes' hash and .fpm, a glb::ModelFile as an upload made it. Sent
// only to those in its plan, as an image material's picture is.
static bool model_file_name(const ss_ &name)
{
	if(name.size() != 22 || name.compare(0, 2, "g_") != 0 ||
			name.compare(18, 4, ".fpm") != 0)
		return false;
	for(size_t i = 2; i < 18; i++)
		if(!isdigit((unsigned char)name[i]) && (name[i] < 'a' || name[i] > 'f'))
			return false;
	return true;
}
// [FP_FURNITURE_GLB] Standard base64 decoded (an agent's import_model),
// padding and whitespace skipped; "" for any other character
static ss_ unbase64(const ss_ &in)
{
	ss_ out;
	uint32_t buf = 0;
	int bits = 0;
	for(char ch : in){
		const char *a = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
		if(ch == '=' || ch == '\n' || ch == '\r' || ch == ' ')
			continue;
		const char *p = ch ? strchr(a, ch) : nullptr;
		if(!p)
			return "";
		buf = buf << 6 | (uint32_t)(p - a);
		bits += 6;
		if(bits >= 8){
			bits -= 8;
			out += (char)(buf >> bits & 0xff);
		}
	}
	return out;
}
static ss_ model_file(const ss_ &d)
{
	return "g_"+interface::sha256::hex(interface::sha256::calculate(d))
			.substr(0, 16)+".fpm";
}

// A PNG's or a JPEG's size as its header says, read before anything decodes
// it: a PNG's IHDR (first, where stb_image reads it), a JPEG's first frame
// header of the kinds stb_image reads (SOF0-2) after the markers before it
static bool image_header_size(const ss_ &d, uint32_t &w, uint32_t &h)
{
	auto u = [&](size_t i){ return (uint32_t)(uint8_t)d[i]; };
	if(d.size() >= 24 && d.compare(0, 8, "\x89PNG\r\n\x1a\n", 8) == 0 &&
			d.compare(12, 4, "IHDR") == 0){
		w = u(16) << 24 | u(17) << 16 | u(18) << 8 | u(19);
		h = u(20) << 24 | u(21) << 16 | u(22) << 8 | u(23);
		return true;
	}
	if(d.size() < 4 || u(0) != 0xff || u(1) != 0xd8)
		return false;
	for(size_t i = 2; i + 4 <= d.size();){
		if(u(i) != 0xff)
			return false;
		const uint32_t m = u(i + 1);
		if(m == 0xff){ // fill
			i++;
			continue;
		}
		if(m >= 0xc0 && m <= 0xc2){
			if(i + 9 > d.size())
				return false;
			h = u(i + 5) << 8 | u(i + 6);
			w = u(i + 7) << 8 | u(i + 8);
			return true;
		}
		const uint32_t len = u(i + 2) << 8 | u(i + 3);
		if(len < 2)
			return false;
		i += 2 + len;
	}
	return false;
}

// A PNG or a JPEG with only what draws it: a PNG's IHDR, PLTE, tRNS, IDAT
// and IEND chunks, a JPEG's segments but APP0-13, APP15 and COM (Adobe's
// APP14 says how its colours are stored). What a camera or an editor put
// in beside the picture (EXIF's place and time, text, profiles,
// thumbnails) is not passed on to a plan's members and its exports. ""
// when the chunks or segments do not hold together; a JPEG cut short
// gets its end marker.
// simplified: kept as sent but for these; re-encoding would make a JPEG
// lose a little each time a plan is imported or pasted, and its name with it
static ss_ image_stripped(const ss_ &d)
{
	auto u = [&](size_t i){ return (uint32_t)(uint8_t)d[i]; };
	ss_ out;
	if(d.compare(0, 8, "\x89PNG\r\n\x1a\n", 8) == 0){
		out = d.substr(0, 8);
		for(size_t i = 8; i + 12 <= d.size();){
			const uint32_t len = u(i) << 24 | u(i + 1) << 16 | u(i + 2) << 8 | u(i + 3);
			if(len > d.size() - i - 12)
				return "";
			const ss_ type = d.substr(i + 4, 4);
			if(type == "IHDR" || type == "PLTE" || type == "tRNS" ||
					type == "IDAT" || type == "IEND")
				out += d.substr(i, 12 + len);
			if(type == "IEND")
				return out;
			i += 12 + len;
		}
		return "";
	}
	if(d.size() < 4 || u(0) != 0xff || u(1) != 0xd8)
		return "";
	out = d.substr(0, 2);
	for(size_t i = 2; i + 2 <= d.size();){
		const uint32_t m = u(i + 1);
		if(u(i) != 0xff)
			return "";
		if(m == 0xff){ // fill
			i++;
			continue;
		}
		if(m == 0xd9)
			return out+"\xff\xd9";
		if(i + 4 > d.size())
			break;
		const size_t len = u(i + 2) << 8 | u(i + 3);
		if(len < 2 || i + 2 + len > d.size())
			return "";
		size_t end = i + 2 + len;
		// A scan's data runs to the next marker but a restart (FFD0-7);
		// FF00 is a byte of it
		if(m == 0xda){
			while(end < d.size() && !(u(end) == 0xff && end + 1 < d.size() &&
					u(end + 1) != 0 && (u(end + 1) < 0xd0 || u(end + 1) > 0xd7)))
				end++;
			// cut short after an FF: dropped, or a second strip would read
			// it with the end marker's as a fill and drop it then
			if(end == d.size() && end > i + 2 + len && u(end - 1) == 0xff)
				end--;
		}
		if(!((m >= 0xe0 && m <= 0xef && m != 0xee) || m == 0xfe))
			out += d.substr(i, end - i);
		i = end;
	}
	return out+"\xff\xd9";
}

// An image material's picture's refusal ([FP_IMAGE_MATERIAL]), at the
// trust boundary: a PNG or a JPEG of MAX_MAT_IMAGE_BYTES at most, its
// sides by its header MAX_MAT_IMAGE_SIDE at most before anything decodes
// it, then decoded whole by stb_image (as a client's image_load_data reads
// it, util/fuzz/image_data_fuzz.cpp) to the same size. "" with its size
// and average colour (0xrrggbb, of 64 x 64 points over it), or why not.
static ss_ image_refusal(const ss_ &d, int32_t &w, int32_t &h, int32_t &avg)
{
	uint32_t hw = 0, hh = 0;
	if(d.size() > MAX_MAT_IMAGE_BYTES)
		return "The picture is over "+itos((int)(MAX_MAT_IMAGE_BYTES >> 20))+
				" MiB";
	if(!image_header_size(d, hw, hh))
		return "Not a PNG or a JPEG picture";
	if(hw < 1 || hh < 1 || hw > MAX_MAT_IMAGE_SIDE || hh > MAX_MAT_IMAGE_SIDE)
		return "The picture is "+itos((int)hw)+" x "+itos((int)hh)+
				" pixels; "+itos((int)MAX_MAT_IMAGE_SIDE)+" a side at most";
	int x = 0, y = 0, n = 0;
	stbi_uc *p = stbi_load_from_memory((const stbi_uc*)d.data(), (int)d.size(),
			&x, &y, &n, 0);
	if(!p || x != (int)hw || y != (int)hh){
		stbi_image_free(p);
		return "The picture does not decode";
	}
	double c[3] = {0, 0, 0};
	const int N = 64;
	for(int j = 0; j < N; j++)
		for(int i = 0; i < N; i++){
			const stbi_uc *q = p + ((size_t)(j * y / N) * x + i * x / N) * n;
			for(int k = 0; k < 3; k++)
				c[k] += q[n < 3 ? 0 : k];
		}
	stbi_image_free(p);
	avg = 0;
	for(int k = 0; k < 3; k++)
		avg = avg * 256 + std::min(255, (int)(c[k] / (N * N) + 0.5));
	w = (int32_t)hw;
	h = (int32_t)hh;
	return "";
}

// [FP_FURNITURE_GLB] A model file's refusal (glb::check(), its texture by
// image_refusal()), or "" and its triangles
static ss_ model_refusal(const ss_ &d, size_t &tris)
{
	glb::ModelFile m;
	if(d.size() > MAX_IMAGE_BYTES)
		return "The model file is too big";
	const ss_ why = glb::check(d, m);
	if(!why.empty())
		return why;
	int32_t w, h, avg;
	if(!m.png.empty() && !image_refusal(m.png, w, h, avg).empty())
		return "The model's texture does not decode";
	tris = m.idx.size() / 3;
	return "";
}

// Its name in images/ (material_image_name()), by its bytes
static ss_ material_image_file(const ss_ &d)
{
	return "m_"+interface::sha256::hex(interface::sha256::calculate(d))
			.substr(0, 16)+(d.compare(0, 4, "\x89PNG") == 0 ? ".png" : ".jpg");
}

// A file's bytes, "" when it does not read; its first `max` with `max`
static ss_ read_bytes(const ss_ &path, size_t max = 0)
{
	std::ifstream is(path, std::ios::binary);
	if(max){
		ss_ d(max, '\0');
		is.read(&d[0], max);
		d.resize(is.gcount());
		return d;
	}
	std::ostringstream data;
	data<<is.rdbuf();
	return is.good() || is.eof() ? data.str() : "";
}

struct Op
{
	// 0 create, 1 set, 2 delete, 3 restore: create again under the id it
	// had, which is what an undo of a delete sends
	uint8_t op = 0;
	Entity ent;
	template<class Archive>
	void serialize(Archive &archive){
		archive(op, ent);
	}
};

// Where a user is and what they have selected, as the others are shown it
struct Presence
{
	uint8_t view = 0;         // 0 the plan, 1 the 3D camera
	int32_t cx = 0, cz = 0;   // the cursor on the floor, mm
	int32_t px = 0, py = 0, pz = 0; // the camera, mm
	int32_t yaw = 0, pitch = 0;     // millidegrees
	sv_<int32_t> sel;
	template<class Archive>
	void serialize(Archive &archive){
		archive(view, cx, cz, px, py, pz, yaw, pitch, sel);
	}
};

struct Peer
{
	ss_ name; // empty until logged in
	ss_ address;
	ss_ plan; // the plan the user is in ([FP_PLANS] 3), or ""
	// [FP_MCP] the server's camera: in a plan unseen, never in its counts
	bool camera = false;

	Presence presence;
	bool has_presence = false;
	// Rate limit: a bucket of operations refilled per second
	double op_budget = 0;
	// And one for what is passed on to everyone in the plan or is heavy to
	// make -- presence, previews, chat, an export -- which had none
	// ([SECURITY_RUN_1]). Taken by spend_msg().
	double msg_budget = 0;
	// [FP_IMAGE_MATERIAL] The pictures uploaded since the last batch, which
	// the next may name: kept when an upload takes the unused ones away
	// simplified: any batch ends it, not only the one naming them
	set_<ss_> pics_pending;
};

static const double OPS_PER_SECOND = 400;
static const double OPS_BURST = 4000;
// An edit's rule checks cost an operation this much of their work
// (Plan::m_check_work): the burst covers the most an edit may take
static const double CHECK_WORK_AN_OP = 25000;
// A presence or a preview costs 1 (a drag sends both at its frame rate), a
// chat line 20, an export 100: five lines a second, one export a second
static const double MSGS_PER_SECOND = 100;
static const double MSGS_BURST = 200;

struct VoxelEdit
{
	int32_t seq = 0;
	int32_t def = 0;
	// cell -> palette entry, 0 for none
	std::map<int32_t, int32_t> sets;
	template<class Archive>
	void serialize(Archive &archive){
		archive(seq, def, sets);
	}
};

struct LockRequest
{
	int32_t seq = 0;
	sv_<int32_t> ids;
	template<class Archive>
	void serialize(Archive &archive){
		archive(seq, ids);
	}
};

struct Preview
{
	int32_t peer = 0;
	sv_<Entity> ents;
	template<class Archive>
	void serialize(Archive &archive){
		archive(peer, ents);
	}
};

struct PresenceOut
{
	int32_t peer = 0;
	ss_ name;
	Presence p;
	template<class Archive>
	void serialize(Archive &archive){
		archive(peer, name, p);
	}
};

static bool valid_voxel_key(int32_t key)
{
	// Three bytes, each a cell coordinate + VOXEL_RANGE
	return key >= 0 && key < (1 << 24);
}


#include "plan.h"

// How long a plan with nobody in it stays open ([FP_PLANS] 3)
static const float PLAN_IDLE_S = 60;
// **Storage per user** ([FP_GROUPS]; user, 2026-10-07): the plans a user
// owns, with their pictures, at most this; the server's admin uncounted
static const uint64_t USER_BYTES = 5 * 1024 * 1024;
// An account's agents' undo, as stored (Module::m_agent_undo)
static const uint64_t AGENT_UNDO_BYTES = 2 * USER_BYTES;

// [FP_ABUSE] (user, 2026-10-08) open registration made safe. Per account:
// plans owned and groups made; per group, invites pending; per inviter,
// invites a calendar day; after a decline, no invite from the group for
// DECLINE_WAIT_S. Trust: edits on TRUST_DAYS calendar days while a member
// of a trusted group, a group whose admins are all trusted.
static const size_t MAX_PLANS = 50;
static const size_t MAX_MADE_GROUPS = 10;
static const size_t MAX_PENDING_INVITES = 20;
static const int MAX_INVITES_A_DAY = 50;
static const int64_t DECLINE_WAIT_S = 7 * 86400;
static const int TRUST_DAYS = 3;

// The calendar, in seconds, which --sim-clock moves ([SIM_CLOCK])
static int64_t calendar_s()
{
	return interface::os::wall_us() / 1000000;
}

// **A group** ([FP_GROUPS]; user, 2026-10-07): members (admins are
// members with that role), the invites it has out and the plans its
// members shared into it. Seen by its members only; an invitee sees its
// name. One key each in the _groups save.
struct Group
{
	ss_ name;
	std::map<ss_, ss_> members; // user -> "admin" or "member"
	std::map<ss_, ss_> invites; // user -> who invited them
	std::map<ss_, ss_> shares;  // plan -> "viewer" or "editor"

	template<class Archive>
	void serialize(Archive &archive){
		archive(name, members, invites, shares);
	}
};

// [FP_ABUSE] What a group keeps beside that, under a key of its own so
// the groups saved before it load as they are: who made it, when each
// member joined (calendar s; 0 before this), who declined an invite and
// when, and who takes no invites from it
struct GroupMore
{
	ss_ creator;
	std::map<ss_, int64_t> joined;
	std::map<ss_, int64_t> declined;
	std::map<ss_, int64_t> blocked;

	template<class Archive>
	void serialize(Archive &archive){
		archive(creator, joined, declined, blocked);
	}
};

// A plan's name: what a save's directory can be called on every system,
// and never the server's own store, whose name begins with _
static bool valid_plan_name(const ss_ &name)
{
	if(name.empty() || name.size() > 40 || name[0] == '_')
		return false;
	for(char c : name)
		if(!(isalnum((unsigned char)c) || c == '_' || c == '-'))
			return false;
	return true;
}

// [FP_PLAN_LIST] Names as a person orders them: case aside, and a run of
// digits by its number ("v2" before "v10"); the bytes last, so that no
// two names tie
static bool name_less(const ss_ &a, const ss_ &b)
{
	size_t i = 0, j = 0;
	while(i < a.size() && j < b.size()){
		if(isdigit((unsigned char)a[i]) && isdigit((unsigned char)b[j])){
			size_t ie = i, je = j;
			while(ie < a.size() && isdigit((unsigned char)a[ie])) ie++;
			while(je < b.size() && isdigit((unsigned char)b[je])) je++;
			// The numbers without their leading zeros: the longer is larger
			size_t is = i, js = j;
			while(is + 1 < ie && a[is] == '0') is++;
			while(js + 1 < je && b[js] == '0') js++;
			if(ie - is != je - js)
				return ie - is < je - js;
			const int c = a.compare(is, ie - is, b, js, je - js);
			if(c != 0)
				return c < 0;
			i = ie, j = je;
			continue;
		}
		const int ca = tolower((unsigned char)a[i]),
				cb = tolower((unsigned char)b[j]);
		if(ca != cb)
			return ca < cb;
		i++, j++;
	}
	if(a.size() - i != b.size() - j)
		return a.size() - i < b.size() - j;
	return a < b;
}

struct Module: public interface::Module
{
	interface::Server *m_server;
	// The plans in use, by name
	std::map<ss_, up_<Plan>> m_plans;
	float m_flush_timer = 0;

	// Who is here; a name once they have joined, which the accounts
	// module says ([VANILLA_PUBLIC] 2: the server's accounts are
	// builtin/accounts')
	std::map<network::PeerId, Peer> m_peers;

	// [FP_GROUPS] by id, and where they are kept
	std::map<int32_t, Group> m_groups;
	std::map<int32_t, GroupMore> m_more;
	// [FP_ABUSE] the calendar day each user's last edit was noted on
	std::map<ss_, int64_t> m_edit_day;
	int32_t m_next_group = 1;
	storage::Save *m_groups_save = nullptr;
	// [FP_GROUP_CHAT] each group's last lines, for a member who comes
	// later (simplified: in memory, gone at a restart -- the user's pick)
	std::map<int32_t, std::deque<ss_>> m_group_chat;

	Module(interface::Server *server):
		interface::Module(MODULE),
		m_server(server)
	{}

	~Module()
	{
		// [FP_MCP] the camera ends with this instance
		if(m_cam.running)
			m_cam.say("stop");
		for(ModelJob &j : m_model_jobs)
			end_model_job(j);
	}

	void init()
	{
		check_backups_to_drop();
		m_server->sub_event(this, Event::t("core:start"));
		m_server->sub_event(this, Event::t("core:continue"));
		m_server->sub_event(this, Event::t("core:unload"));
		m_server->sub_event(this, Event::t("core:shutdown"));
		// [USER_DIR_COPY] An operator's save_now: what shutdown saves
		m_server->sub_event(this, Event::t("core:save"));
		m_server->sub_event(this, Event::t("core:tick"));
		m_server->sub_event(this, Event::t("network:client_connected"));
		m_server->sub_event(this, Event::t("network:client_disconnected"));
		m_server->sub_event(this, Event::t("accounts:login"));
		m_server->sub_event(this, Event::t("accounts:privs"));
		m_server->sub_event(this, Event::t("accounts:deleted"));
		m_server->sub_event(this, Event::t("accounts:agent_revoked"));
		m_server->sub_event(this, Event::t("network:http_request"));
		for(const char *name : {"fp:open", "fp:leave_plan",
				"fp:copy_plan", "fp:plan_admin", "fp:batch", "fp:chat",
				"fp:voxels", "fp:lock", "fp:unlock",
				"fp:preview", "fp:presence", "fp:export", "fp:import",
				"fp:backups", "fp:open_backup", "fp:restore_backup",
				"fp:set_editing", "fp:group", "fp:group_chat",
				"fp:branch_point", "fp:agent", "fp:favourite", "fp:image",
				"fp:model"})
			m_server->sub_event(this,
					Event::t(ss_("network:packet_received/")+name));
	}

	void event(const Event::Type &type, const Event::Private *p)
	{
		EVENT_VOIDN("core:start", on_start)
		EVENT_VOIDN("core:continue", on_start)
		EVENT_VOIDN("core:unload", flush_all)
		EVENT_VOIDN("core:shutdown", flush_all)
		EVENT_VOIDN("core:save", flush_all)
		EVENT_TYPEN("core:tick", on_tick, interface::TickEvent)
		EVENT_TYPEN("network:client_connected", on_client_connected,
				network::NewClient)
		EVENT_TYPEN("network:client_disconnected", on_client_disconnected,
				network::OldClient)
		EVENT_TYPEN("accounts:login", on_accounts_login, accounts::Login)
		EVENT_TYPEN("accounts:privs", on_accounts_privs, accounts::Login)
		EVENT_TYPEN("accounts:deleted", on_accounts_deleted, accounts::Login)
		EVENT_TYPEN("accounts:agent_revoked", on_agent_revoked, accounts::Login)
		EVENT_TYPEN("network:packet_received/fp:open", on_open,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:leave_plan", on_leave_plan,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:copy_plan", on_copy_plan,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:favourite", on_favourite,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:branch_point", on_branch_point,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:export", on_export,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:import", on_import,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:plan_admin", on_plan_admin,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:backups", on_backups,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:open_backup", on_open_backup,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:restore_backup",
				on_restore_backup, network::Packet)
		EVENT_TYPEN("network:packet_received/fp:set_editing",
				on_set_editing, network::Packet)
		EVENT_TYPEN("network:packet_received/fp:group", on_group,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:batch", on_batch,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:image", on_image,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:model", on_model,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:chat", on_chat,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:group_chat", on_group_chat,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:voxels", on_voxels,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:lock", on_lock,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:unlock", on_unlock,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:preview", on_preview,
				network::Packet)
		EVENT_TYPEN("network:packet_received/fp:presence", on_presence,
				network::Packet)
		EVENT_TYPEN("network:http_request", on_http, network::HttpRequest)
		EVENT_TYPEN("network:packet_received/fp:agent", on_agent_answer,
				network::Packet)
	}

	// The start

	// One key of what the launcher asked for through the server's -u, as
	// apps/vanilla reads it: a value of the shape a save name has, or ""
	ss_ launch_param(const ss_ &key_name)
	{
		return interface::launch_param(
				m_server->get_config().get<ss_>("untrusted_launch"), key_name);
	}

	// A plan the launcher named (save=<name>), which the local user is
	// offered first
	ss_ m_launch_plan;

	void on_start()
	{
		// [PAGE_TITLE] the web page's title, when the admin gave none
		network::access(m_server, [&](network::Interface *i){
			i->set_page_title("Floor planner", false);
		});
		// One user's two clients, one editing and one viewing
		// ([FP_TWO_CLIENTS])
		accounts::access(m_server, [&](accounts::Interface *i){
			i->set_multiple_logins(true);
			// [FP_MCP] agent tokens and sign-ins for this app's endpoint
			i->set_agents_app("Floor planner");
		});
		m_launch_plan = launch_param("save");
		// Backups opened to look at when the server last stopped
		storage::access(m_server, [&](storage::Interface *istorage){
			for(const storage::SaveInfo &i : istorage->list_unsized())
				if(i.name.compare(0, 8, "_backup-") == 0)
					istorage->remove(i.name);
			m_groups_save = istorage->open("_groups");
			if(!m_groups_save)
				m_groups_save = istorage->create("_groups");
		});
		if(!m_groups_save)
			throw Exception("floorplanner: could not open or create _groups");
		load_groups();
		end_public();
		// The Server window's Accounts page has what each keeps
		usage_all();
	}

	// **No public plans** ([FP_GROUPS]; user, 2026-10-07): a plan's
	// meta/public, which gave everyone a role, goes at the first start
	// that has groups; each plan it opened is in the log once, and the
	// setting stays as meta/public_was
	void end_public()
	{
		for(const ss_ &name : plan_names()){
			storage::access(m_server, [&](storage::Interface *istorage){
				storage::Save *save = istorage->open(name);
				if(!save)
					return;
				storage::Store *store = save->store("main");
				ss_ v, owner;
				if(store->get("meta/public", v)){
					store->get("meta/owner", owner);
					if(v != "0")
						log_w(MODULE, "The plan %s (%s's) was %s by everyone; "
								"now only by its owner, its members and its "
								"groups", cs(name), cs(owner), v == "2" ?
								"editable" : "readable");
					store->set("meta/public_was", v);
					store->remove("meta/public");
				}
				istorage->close(save);
			});
		}
	}

	// Plans

	// The plan of that name in use, opened (with create, made when it is not
	// there) if it is not; nullptr if it could not be
	Plan* open_plan(const ss_ &name, bool create)
	{
		auto it = m_plans.find(name);
		if(it != m_plans.end())
			return it->second.get();
		m_closed_meta.erase(name);
		if(!valid_plan_name(name))
			return nullptr;
		up_<Plan> plan(new Plan(m_server, name));
		// [FP_PLAN_LIST] Its save file's time before this open writes
		std::map<ss_, int64_t> mod;
		plan_names(&mod);
		storage::access(m_server, [&](storage::Interface *istorage){
			plan->m_save = istorage->open(name);
			if(plan->m_save){
				// A copy of the plan as it was, before anything touches it,
				// when it changed since the last: what an undo that lives
				// only for a session cannot give back
				ss_ path = plan->m_save->path();
				ss_ unbacked;
				plan->m_save->store("main")->get("meta/unbacked", unbacked);
				sv_<int64_t> ids = Plan::list_backups(path);
				plan->m_last_backup = ids.empty() ? 0 : std::max<int64_t>(0, ids[0]);
				if(unbacked != "0" || ids.empty()){
					istorage->close(plan->m_save);
					plan->backup(path);
					plan->m_save = istorage->open(name);
					if(plan->m_save)
						plan->m_save->store("main")->set("meta/unbacked", "0");
				}
			} else if(create){
				plan->m_save = istorage->create(name);
				plan->m_last_backup = (int64_t)time(nullptr);
			}
		});
		if(!plan->m_save){
			log_w(MODULE, "Could not open or create the plan %s", cs(name));
			return nullptr;
		}
		plan->m_store = plan->m_save->store("main");
		if(!plan->load()){
			close_save(plan.get());
			return nullptr;
		}
		plan->flush();
		plan->m_edits = true;
		// A plan from before meta/edited: its file's time, before its close
		// moves it whether or not it was edited (edited_s())
		ss_ v;
		if(!plan->m_store->get("meta/edited", v) && mod.count(name))
			plan->m_store->set("meta/edited", itos(mod[name] / 1000000));
		plan->find_images();
		log_i(MODULE, "Opened the plan %s", cs(name));
		Plan *p = plan.get();
		m_plans[name] = std::move(plan);
		return p;
	}

	void close_save(Plan *plan)
	{
		storage::access(m_server, [&](storage::Interface *istorage){
			istorage->close(plan->m_save);
		});
		plan->m_save = nullptr;
		plan->m_store = nullptr;
	}

	void close_plan(const ss_ &name)
	{
		m_closed_meta.erase(name);
		auto it = m_plans.find(name);
		if(it == m_plans.end())
			return;
		it->second->flush();
		const bool view = !it->second->m_backup_of.empty();
		if(!view)
			it->second->m_store->set("meta/bytes", itos(it->second->bytes()));
		close_save(it->second.get());
		m_plans.erase(it);
		if(view){
			storage::access(m_server, [&](storage::Interface *istorage){
				istorage->remove(name);
			});
		}
		log_i(MODULE, "Closed the plan %s", cs(name));
	}

	void flush_all()
	{
		for(auto &pair : m_plans)
			pair.second->flush();
	}

	// Whether a plan of this name, in any case, is there: a new plan's name
	// must not be one, because Windows' and macOS' file systems take "ALICE"
	// for "alice" and an exact compare let a new plan open, own and
	// overwrite another's ([SECURITY_RUN_1]). Opening one is by its exact
	// name.
	bool name_taken(const ss_ &name)
	{
		auto lower = [](ss_ s){
			for(char &c : s)
				c = (char)tolower((unsigned char)c);
			return s;
		};
		const ss_ l = lower(name);
		for(const ss_ &n : plan_names())
			if(lower(n) == l)
				return true;
		return false;
	}

	// By name_less; `modified_us` gets each one's save file's time
	sv_<ss_> plan_names(std::map<ss_, int64_t> *modified_us = nullptr)
	{
		sv_<ss_> names;
		storage::access(m_server, [&](storage::Interface *istorage){
			for(const storage::SaveInfo &i : istorage->list_unsized()){
				if(!valid_plan_name(i.name))
					continue;
				names.push_back(i.name);
				if(modified_us)
					(*modified_us)[i.name] = i.modified_us;
			}
		});
		std::sort(names.begin(), names.end(), name_less);
		return names;
	}
	bool plan_exists(const ss_ &name)
	{
		const sv_<ss_> names = plan_names();
		return std::find(names.begin(), names.end(), name) != names.end();
	}

	// Who a plan is whose ([FP_PLANS] 2): read from the plan's store, which
	// for a plan not in use is opened for it
	struct PlanMeta
	{
		ss_ name;
		ss_ owner;
		std::map<ss_, ss_> roles; // name -> editor or viewer
		uint64_t bytes = 0;       // a closed plan's, as last closed
		int64_t edited = 0;       // Plan::flush()'s meta/edited; 0 none
	};

	PlanMeta read_meta(storage::Store *store, const ss_ &name)
	{
		PlanMeta m;
		m.name = name;
		ss_ v;
		if(store->get("meta/owner", v))
			m.owner = v;
		if(store->get("meta/edited", v))
			m.edited = atoll(v.c_str());
		for(const ss_ &key : store->list("role/"))
			if(store->get(key, v))
				m.roles[key.substr(5)] = v;
		return m;
	}

	// A closed plan's meta as last read: it changes only while the plan is
	// open, and reading it opened the save each time -- every plan for each
	// peer on the plans page, after each open, leave or group change, held
	// the server for seconds ([SECURITY_RUN_3]). Dropped when the plan
	// opens or closes, and when a closed one's store is written to.
	std::map<ss_, PlanMeta> m_closed_meta;

	PlanMeta plan_meta(const ss_ &name)
	{
		auto it = m_plans.find(name);
		if(it != m_plans.end()){
			PlanMeta m = read_meta(it->second->m_store, name);
			m.bytes = it->second->bytes();
			return m;
		}
		auto cached = m_closed_meta.find(name);
		if(cached != m_closed_meta.end())
			return cached->second;
		PlanMeta m;
		m.name = name;
		storage::access(m_server, [&](storage::Interface *istorage){
			storage::Save *save = istorage->open(name);
			if(!save)
				return;
			storage::Store *store = save->store("main");
			m = read_meta(store, name);
			ss_ v;
			if(store->get("meta/bytes", v)){
				m.bytes = std::stoull("0"+v);
			} else {
				// Closed before [FP_GROUPS]: its files
				namespace fs = interface::fs;
				const ss_ path = save->path();
				for(const char *f : {"/save.sqlite", "/save.sqlite-wal"})
					if(fs::path_exists(path+f))
						m.bytes += fs::file_size(path+f);
				for(const fs::Node &n : fs::list_directory(path+"/images"))
					if(!n.is_directory)
						m.bytes += fs::file_size(path+"/images/"+n.name);
			}
			istorage->close(save);
			m_closed_meta[name] = m;
		});
		return m;
	}

	bool is_admin(const ss_ &user)
	{
		return accounts::level(m_server, user) >= accounts::LV_ADMIN;
	}

	// What a user is in a plan: admin, owner, editor, viewer, or "" (not
	// let in). Past owner and admin, the highest of their own role and
	// those of the groups they are in that it is shared with ([FP_GROUPS]).
	// admin false: the user's own role, the Host's reach left out ([FP_MCP]:
	// an admin's agent by a builder's token)
	ss_ role_in(const PlanMeta &m, const ss_ &user, bool admin = true)
	{
		// Owner first: the admin's own plan is theirs as well
		if(!m.owner.empty() && m.owner == user)
			return "owner";
		if(admin && is_admin(user))
			return "admin";
		auto rank = [](const ss_ &r){
			return r == "editor" ? 2 : r == "viewer" ? 1 : 0;
		};
		ss_ role;
		auto it = m.roles.find(user);
		if(it != m.roles.end())
			role = it->second;
		for(auto &pair : m_groups){
			const Group &g = pair.second;
			auto share = g.shares.find(m.name);
			if(share != g.shares.end() && g.members.count(user) &&
					rank(share->second) > rank(role))
				role = share->second;
		}
		return role;
	}

	static bool role_edits(const ss_ &role)
	{
		return role == "admin" || role == "owner" || role == "editor";
	}

	static bool role_manages(const ss_ &role)
	{
		return role == "admin" || role == "owner";
	}

	// Whether `cost` of the peer's message budget is there, taken if so
	bool spend_msg(network::PeerId peer, double cost)
	{
		auto it = m_peers.find(peer);
		if(it == m_peers.end() || it->second.msg_budget < cost)
			return false;
		it->second.msg_budget -= cost;
		return true;
	}

	Plan* plan_of(network::PeerId peer)
	{
		auto it = m_peers.find(peer);
		if(it == m_peers.end() || it->second.name.empty() ||
				it->second.plan.empty())
			return nullptr;
		auto p = m_plans.find(it->second.plan);
		return p == m_plans.end() ? nullptr : p->second.get();
	}

	// In a backup, whoever may read the plan it is of reads it, and nobody
	// more
	ss_ peer_role(network::PeerId peer)
	{
		Plan *plan = plan_of(peer);
		if(plan && !plan->m_backup_of.empty())
			return role_in(plan_meta(plan->m_backup_of),
					m_peers[peer].name).empty() ? "" : "viewer";
		return plan ? role_in(read_meta(plan->m_store, plan->m_name),
				m_peers[peer].name) : "";
	}

	// **Viewing or editing** (user, 2026-09-30): a plan opens for viewing,
	// and one whose role edits switches to editing in the pause menu. **Per
	// connection** ([FP_TWO_CLIENTS], user 2026-10-03): one user's two
	// clients, one editing and one viewing. It is for the plan it was
	// switched on in, so entering another puts that client back to viewing;
	// EDITING_IDLE_S without an edit puts it back too, and so does leaving.
	// In memory: a server restart has everyone viewing.
	static constexpr int64_t EDITING_IDLE_S = 30 * 60;
	struct Editing
	{
		ss_ plan;
		int64_t last = 0; // the last edit, or the switch
	};
	std::map<network::PeerId, Editing> m_editing; // by connection
	float m_editing_timer = 0;

	bool editing(network::PeerId peer, const ss_ &plan)
	{
		auto it = m_editing.find(peer);
		return it != m_editing.end() && it->second.plan == plan &&
				(int64_t)time(nullptr) - it->second.last < EDITING_IDLE_S;
	}

	// Whether a peer may edit now; asking is an edit's attempt, which keeps
	// editing on
	bool can_edit(network::PeerId peer)
	{
		Plan *plan = plan_of(peer);
		if(!plan || !role_edits(peer_role(peer)) || !editing(peer, plan->m_name))
			return false;
		m_editing[peer].last = (int64_t)time(nullptr);
		return true;
	}

	ss_ edit_refusal(network::PeerId peer)
	{
		return role_edits(peer_role(peer)) ?
				"You are viewing: switch to Editing in the toolbar" :
				"You cannot edit this plan";
	}

	void on_set_editing(const network::Packet &packet)
	{
		uint8_t on = 0;
		Plan *plan = plan_of(packet.sender);
		if(!plan || !unpack(packet.data, on))
			return;
		const ss_ user = m_peers[packet.sender].name;
		if(on && role_edits(peer_role(packet.sender))){
			Editing &e = m_editing[packet.sender];
			e.plan = plan->m_name;
			e.last = (int64_t)time(nullptr);
			log_i(MODULE, "%s (%i) is editing %s", cs(user),
					(int)packet.sender, cs(plan->m_name));
		} else {
			m_editing.erase(packet.sender);
		}
		send_privs(packet.sender);
	}

	// Editing that has gone EDITING_IDLE_S without an edit: back to viewing,
	// and that client told
	void expire_editing()
	{
		const int64_t now = (int64_t)time(nullptr);
		sv_<network::PeerId> gone;
		for(auto &pair : m_editing)
			if(now - pair.second.last >= EDITING_IDLE_S)
				gone.push_back(pair.first);
		for(network::PeerId peer : gone){
			m_editing.erase(peer);
			if(m_peers.count(peer) == 0)
				continue;
			send_privs(peer);
			send(peer, "fp:chat", pack(ss_(
					"*** Back to viewing: no edits for 30 minutes")));
		}
	}

	struct PlanRow
	{
		ss_ name;
		ss_ owner;
		ss_ role;       // the user's
		int32_t here = 0;
		// [FP_PLAN_LIST] Seconds since its last edit, -1 not known; and its
		// star: 0 none (no account to keep it), 1 off, 2 a favourite
		int32_t age = -1;
		uint8_t star = 0;
		template<class Archive>
		void serialize(Archive &archive){
			archive(name, owner, role, here, age, star);
		}
	};

	// [FP_PLAN_LIST] When a plan was last edited, unix seconds, 0 not known:
	// its meta/edited (Plan::flush(), each second while it is edited;
	// open_plan() gives a plan from before the key its file's time). One
	// not opened since, or made and never edited, by its save file's time
	// (SaveInfo::modified_us), which moves only when the save is
	// checkpointed: at its close, edited or not
	int64_t edited_s(const PlanMeta &m, const std::map<ss_, int64_t> &mod)
	{
		if(m.edited > 0)
			return m.edited;
		auto it = mod.find(m.name);
		return it == mod.end() ? 0 : it->second / 1000000;
	}

	// [FP_PLAN_LIST] **The favourites, per account**: a line a plan, in the
	// _groups save's store "fav" under the account's name. A guest (a name
	// no account has) keeps none
	bool keeps_favourites(const ss_ &user)
	{
		bool yes = false;
		accounts::access(m_server, [&](accounts::Interface *i){
			yes = i->exists(user);
		});
		return yes;
	}
	set_<ss_> favourites(const ss_ &user)
	{
		set_<ss_> out;
		ss_ v;
		if(m_groups_save->store("fav")->get(user, v)){
			std::istringstream is(v);
			for(ss_ line; std::getline(is, line);)
				out.insert(line);
		}
		return out;
	}
	// Kept to the plans there are: a deleted plan's star goes at the next
	// change, and a plan made again of its name starts without
	void set_favourites(const ss_ &user, const set_<ss_> &favs)
	{
		ss_ v;
		for(const ss_ &n : plan_names())
			if(favs.count(n))
				v += n+"\n";
		storage::Store *store = m_groups_save->store("fav");
		if(v.empty())
			store->remove(user);
		else
			store->set(user, v);
	}
	void drop_stars(const ss_ &plan)
	{
		for(const ss_ &user : m_groups_save->store("fav")->list("")){
			set_<ss_> favs = favourites(user);
			if(favs.erase(plan))
				set_favourites(user, favs);
		}
	}

	// A star on a plan or off, by its user on the plans page, who gets the
	// list again on each client there
	void on_favourite(const network::Packet &packet)
	{
		auto it = m_peers.find(packet.sender);
		ss_ name;
		if(it == m_peers.end() || it->second.name.empty() ||
				!unpack(packet.data, name) || !spend_msg(packet.sender, 20))
			return;
		const ss_ user = it->second.name;
		if(!keeps_favourites(user))
			return;
		if(!plan_exists(name) || role_in(plan_meta(name), user).empty())
			return;
		set_<ss_> favs = favourites(user);
		const bool on = !favs.erase(name);
		if(on)
			favs.insert(name);
		set_favourites(user, favs);
		log_i(MODULE, "%s: %s %s a favourite", cs(user), cs(name),
				on ? "made" : "no longer");
		for(auto &pair : m_peers)
			if(pair.second.name == user && pair.second.plan.empty())
				send_plans(pair.first);
	}

	// The plans a user may read, as the plan list has them, each with its
	// edited_s(); admin: whether an admin's role reaches every plan
	sv_<std::pair<PlanRow, int64_t>> plan_rows(const ss_ &user, bool admin)
	{
		std::map<ss_, int64_t> mod;
		const sv_<ss_> names = plan_names(&mod);
		const bool stars = keeps_favourites(user);
		const set_<ss_> favs = stars ? favourites(user) : set_<ss_>();
		const int64_t now = (int64_t)time(nullptr);
		std::map<ss_, int32_t> here;
		for(auto &pair : m_peers)
			if(!pair.second.name.empty() && !pair.second.camera)
				here[pair.second.plan]++;
		sv_<std::pair<PlanRow, int64_t>> rows;
		for(const ss_ &name : names){
			PlanMeta m = plan_meta(name);
			PlanRow row;
			row.name = name;
			row.owner = m.owner;
			row.role = role_in(m, user, admin);
			if(row.role.empty())
				continue;
			auto h = here.find(name);
			row.here = h == here.end() ? 0 : h->second;
			const int64_t e = edited_s(m, mod);
			row.age = e > 0 ? (int32_t)std::max<int64_t>(0,
					std::min<int64_t>(now - e, INT32_MAX)) : -1;
			row.star = !stars ? 0 : favs.count(name) ? 2 : 1;
			rows.push_back({row, e});
		}
		return rows;
	}

	// The plans a user may read, to open one or make one ([FP_PLANS] 4)
	void send_plans(network::PeerId peer)
	{
		sv_<PlanRow> rows;
		for(const auto &r : plan_rows(m_peers[peer].name, true))
			rows.push_back(r.first);
		send(peer, "fp:plans", pack(rows));
	}

	// A user into a plan: what it holds, where the others in it are, and what
	// this user may do in it
	void enter_plan(network::PeerId peer_id, Plan *plan)
	{
		Peer &peer = m_peers[peer_id];
		leave_plan(peer_id);
		// Editing is for the plan it was switched on in, this client's
		auto ed = m_editing.find(peer_id);
		if(ed != m_editing.end() && ed->second.plan != plan->m_name){
			m_editing.erase(ed);
			send_privs(peer_id);
		}
		peer.plan = plan->m_name;
		peer.has_presence = false;
		// [FP_RECENT_FOV] When it was last opened, the launcher's recent
		// order (launcher/init.lua's save_opened); an import enters it too
		if(plan->m_backup_of.empty())
			plan->m_store->set("meta/opened", itos((int64_t)time(nullptr)));
		plan->m_idle = 0;
		// (and the server's clock, Unix seconds: the client's sandbox has
		// no year, [FP_PDF_EXPORT]'s date)
		send(peer_id, "fp:entered", pack(plan->m_name, (double)time(nullptr)));
		if(!plan->m_backup_of.empty()){
			// Of, when, and whether this user may restore it
			const bool restore = role_edits(role_in(plan_meta(plan->m_backup_of),
					peer.name));
			send(peer_id, "fp:backup", pack(std::make_pair(
					std::make_pair(plan->m_backup_of, backup_label(
					plan->m_backup_id, (int64_t)time(nullptr))),
					(uint8_t)(restore ? 1 : 0))));
		}
		send_privs(peer_id);
		// (before the entities, so that their first build has them)
		send_material_images(*plan, peer_id);
		sv_<Entity> all;
		for(auto &pair : plan->m_ents)
			all.push_back(pair.second);
		send(peer_id, "fp:snapshot", pack(all));
		sv_<ss_> traced;
		for(const ss_ &name : plan->m_images)
			if(!material_image_name(name) && !model_file_name(name))
				traced.push_back(name);
		send(peer_id, "fp:images", pack(traced));
		send_ghost(plan, peer_id);
		for(auto &pair : plan->m_voxels){
			if(!plan->m_ents.count(pair.first))
				continue;
			VoxelEdit v;
			v.seq = -1;
			v.def = pair.first;
			v.sets = pair.second;
			send(peer_id, "fp:voxels", pack(v));
		}
		// Where the others are
		for(auto &pair : m_peers){
			if(pair.first == peer_id || pair.second.plan != plan->m_name ||
					!pair.second.has_presence)
				continue;
			PresenceOut out;
			out.peer = (int32_t)pair.first;
			out.name = pair.second.name;
			out.p = pair.second.presence;
			send(peer_id, "fp:presence", pack(out));
		}
		log_i(MODULE, "%s entered the plan %s", cs(peer.name),
				cs(plan->m_name));
		if(!peer.camera)
			send_to_plan(plan->m_name, "fp:chat", pack("*** "+peer.name+
					" joined"));
		if(role_manages(peer_role(peer_id)))
			send_members(peer_id);
	}

	// Out of the plan the user is in, if any: their locks go, the others
	// stop showing them
	void leave_plan(network::PeerId peer_id)
	{
		auto it = m_peers.find(peer_id);
		if(it == m_peers.end() || it->second.plan.empty())
			return;
		const ss_ plan = it->second.plan;
		it->second.plan.clear();
		it->second.has_presence = false;
		auto p = m_plans.find(plan);
		if(p != m_plans.end())
			unlock_all(*p->second, peer_id);
		send_to_plan(plan, "fp:gone", pack((int32_t)peer_id));
		if(!it->second.name.empty() && !it->second.camera)
			send_to_plan(plan, "fp:chat", pack("*** "+it->second.name+" left"));
	}

	// Out of the plan and back to the plans page
	void to_plans(network::PeerId peer, const ss_ &why)
	{
		leave_plan(peer);
		send(peer, "fp:closed", pack(why));
		send_plans(peer);
	}

	struct OpenRequest
	{
		ss_ name;
		uint8_t create = 0;
		template<class Archive>
		void serialize(Archive &archive){
			archive(name, create);
		}
	};

	void on_open(const network::Packet &packet)
	{
		auto it = m_peers.find(packet.sender);
		OpenRequest req;
		if(it == m_peers.end() || it->second.name.empty() ||
				!unpack(packet.data, req))
			return;
		const ss_ user = it->second.name;
		auto refuse = [&](const ss_ &why){
			send(packet.sender, "fp:open_result", pack(why));
		};
		if(!valid_plan_name(req.name))
			return refuse("A plan's name is 1 to 40 letters, digits, _ or -, "
					"and cannot start with _");
		const bool exists = plan_exists(req.name);
		if(req.create && (exists || name_taken(req.name)))
			return refuse("There is a plan called "+req.name+" already");
		if(!req.create && !exists)
			return refuse("There is no plan called "+req.name);
		if(exists && role_in(plan_meta(req.name), user).empty())
			return refuse("The plan "+req.name+" is not open to you");
		if(req.create && !plan_refusal(user).empty())
			return refuse(plan_refusal(user));
		Plan *plan = open_plan(req.name, req.create);
		if(!plan)
			return refuse("Could not open the plan "+req.name);
		if(req.create){
			// Anyone can make a plan, and it is theirs
			plan->m_store->set("meta/owner", user);
			usage_add(req.name, user, plan->bytes());
			log_i(MODULE, "%s made the plan %s", cs(user), cs(req.name));
		}
		refuse("");
		enter_plan(packet.sender, plan);
		send_plans_to_idle();
	}

	void on_leave_plan(const network::Packet &packet)
	{
		auto it = m_peers.find(packet.sender);
		if(it == m_peers.end() || it->second.name.empty())
			return;
		to_plans(packet.sender, "");
		send_plans_to_idle();
	}

	// The others on the plans page see who is in which
	void send_plans_to_idle()
	{
		for(auto &pair : m_peers)
			if(!pair.second.name.empty() && pair.second.plan.empty())
				send_plans(pair.first);
	}

	// **A copy of the plan under a new name, which is the copier's**
	// ([FP_COPY], [FP_PLANS] 5). The plan is flushed first, and nothing
	// writes to it until the copy is done, so its database and write-ahead
	// log are copied as they are; its images go with it, its backups and
	// its members do not.
	void on_copy_plan(const network::Packet &packet)
	{
		ss_ name;
		Plan *from_plan = plan_of(packet.sender);
		if(!from_plan || !unpack(packet.data, name))
			return;
		const ss_ user = m_peers[packet.sender].name;
		auto refuse = [&](const ss_ &why){
			send(packet.sender, "fp:open_result", pack(why));
		};
		if(!valid_plan_name(name))
			return refuse("\""+name+"\" is not a name a plan can have");
		if(name_taken(name))
			return refuse("There is a plan called \""+name+"\" already");
		const ss_ full = plan_refusal(user, from_plan->bytes());
		if(!full.empty())
			return refuse(full);
		namespace fs = interface::fs;
		from_plan->flush();
		const ss_ from = from_plan->m_save->path();
		const size_t slash = from.find_last_of("/\\");
		const ss_ to = (slash == ss_::npos ? ss_(".") : from.substr(0, slash))+
				"/"+name;
		fs::create_directories(to+"/images");
		bool ok = fs::copy_file(from+"/save.sqlite", to+"/save.sqlite");
		if(fs::path_exists(from+"/save.sqlite-wal"))
			ok = fs::copy_file(from+"/save.sqlite-wal", to+"/save.sqlite-wal") &&
					ok;
		for(const fs::Node &n : fs::list_directory(from+"/images"))
			if(!n.is_directory)
				ok = fs::copy_file(from+"/images/"+n.name, to+"/images/"+n.name) &&
						ok;
		// Its branch point with it ([FP_GHOST])
		const ss_ dir = slash == ss_::npos ? ss_(".") : from.substr(0, slash);
		if(ok && fs::path_exists(dir+"/"+bp_name(from_plan->m_name)+"/save.sqlite"))
			ok = copy_save(dir+"/"+bp_name(from_plan->m_name),
					dir+"/"+bp_name(name));
		Plan *copy = ok ? open_plan(name, false) : nullptr;
		if(!copy){
			fs::remove_all(dir+"/"+bp_name(name));
			log_e(MODULE, "Could not copy the plan %s into %s",
					cs(from_plan->m_name), cs(to));
			fs::remove_all(to);
			return refuse("Could not copy the plan");
		}
		copy->m_store->set("meta/owner", user);
		for(const ss_ &key : copy->m_store->list("role/"))
			copy->m_store->remove(key);
		usage_add(name, user, copy->bytes());
		log_i(MODULE, "%s copied the plan %s as %s", cs(user),
				cs(from_plan->m_name), cs(name));
		refuse("");
		enter_plan(packet.sender, copy);
		send_plans_to_idle();
	}

	// **The branch point** ([FP_GHOST], user 2026-10-09): the plan as it
	// was, or another plan imported as that, a frozen copy in the save
	// _bp_<plan> beside it -- hidden as every _ name is -- noted in the
	// plan's meta/branch_point ("<time> <from>"). One a plan; a new one
	// replaces it. With the plan's "ghost" setting on, its entities go to
	// everyone in the plan, and the client draws the current layout's
	// walls and rooms of it faded in 2D; the ids are the plan's own, a
	// copy keeping them, so a layout is matched by its id.
	// simplified: the whole save is sent, not only the layout viewed, and
	// its bytes are not counted in the owner's storage
	static ss_ bp_name(const ss_ &plan)
	{
		return "_bp_"+plan;
	}

	// A save's database and write-ahead log into another directory
	static bool copy_save(const ss_ &from, const ss_ &to)
	{
		namespace fs = interface::fs;
		fs::remove_all(to);
		fs::create_directories(to);
		bool ok = fs::copy_file(from+"/save.sqlite", to+"/save.sqlite");
		if(fs::path_exists(from+"/save.sqlite-wal"))
			ok = fs::copy_file(from+"/save.sqlite-wal", to+"/save.sqlite-wal") &&
					ok;
		if(!ok)
			fs::remove_all(to);
		return ok;
	}

	bool ghost_on(Plan *plan)
	{
		ss_ bp;
		if(!plan->m_store || !plan->m_store->get("meta/branch_point", bp) ||
				bp.empty())
			return false;
		for(auto &pair : plan->m_ents){
			if(pair.second.type == "settings"){
				auto it = pair.second.ints.find("ghost");
				return it != pair.second.ints.end() && it->second == 1;
			}
		}
		return false;
	}

	// The branch point's save read, and closed again
	void read_ghost(Plan *plan)
	{
		if(plan->m_ghost_read)
			return;
		plan->m_ghost_read = true;
		plan->m_ghost.clear();
		Plan bp(m_server, bp_name(plan->m_name));
		storage::access(m_server, [&](storage::Interface *istorage){
			bp.m_save = istorage->open(bp.m_name);
		});
		if(!bp.m_save){
			log_w(MODULE, "Could not open the branch point %s", cs(bp.m_name));
			return;
		}
		bp.m_store = bp.m_save->store("main");
		if(bp.load())
			for(auto &pair : bp.m_ents)
				plan->m_ghost.push_back(pair.second);
		close_save(&bp);
	}

	struct GhostOut
	{
		ss_ info;               // "" with no branch point
		sv_<Entity> ents;       // empty with the ghost off
		template<class Archive>
		void serialize(Archive &archive){
			archive(info, ents);
		}
	};

	// To everyone in the plan, or to one peer
	void send_ghost(Plan *plan, network::PeerId only = 0)
	{
		GhostOut out;
		ss_ bp;
		if(plan->m_store && plan->m_store->get("meta/branch_point", bp) &&
				!bp.empty()){
			const size_t sp = bp.find(' ');
			const int64_t t = std::atoll(bp.substr(0, sp).c_str());
			out.info = backup_label(t, (int64_t)time(nullptr))+
					(sp == ss_::npos ? ss_() : ", from "+bp.substr(sp + 1));
		}
		plan->m_ghost_on = ghost_on(plan);
		if(plan->m_ghost_on){
			read_ghost(plan);
			out.ents = plan->m_ghost;
		}
		const ss_ data = pack(out);
		for(auto &pair : m_peers)
			if(pair.second.plan == plan->m_name &&
					(only == 0 || pair.first == only))
				send(pair.first, "fp:ghost", data);
	}

	struct BranchPointRequest
	{
		ss_ cmd;   // "here", "import" or "remove"
		ss_ arg;   // the plan imported
		template<class Archive>
		void serialize(Archive &archive){
			archive(cmd, arg);
		}
	};

	// For whoever may edit the plan; an import needs the other plan read
	void on_branch_point(const network::Packet &packet)
	{
		BranchPointRequest r;
		Plan *plan = plan_of(packet.sender);
		if(!plan || !unpack(packet.data, r))
			return;
		const ss_ user = m_peers[packet.sender].name;
		auto refuse = [&](const ss_ &why){
			send(packet.sender, "fp:chat", pack(why));
		};
		if(!plan->m_backup_of.empty() || !role_edits(peer_role(packet.sender)))
			return refuse("Only the plan's editors can set its branch point");
		namespace fs = interface::fs;
		const ss_ path = plan->m_save->path();
		const size_t slash = path.find_last_of("/\\");
		const ss_ to = (slash == ss_::npos ? ss_(".") : path.substr(0, slash))+
				"/"+bp_name(plan->m_name);
		ss_ said;
		if(r.cmd == "remove"){
			storage::access(m_server, [&](storage::Interface *istorage){
				istorage->remove(bp_name(plan->m_name));
			});
			plan->m_store->remove("meta/branch_point");
			said = user+" removed the branch point";
		} else if(r.cmd == "here" || r.cmd == "import"){
			Plan *from = plan;
			if(r.cmd == "import"){
				if(!plan_exists(r.arg) ||
						role_in(plan_meta(r.arg), user).empty())
					return refuse("No plan called "+r.arg+" is open to you");
				from = open_plan(r.arg, false);
				if(!from)
					return refuse("Could not open the plan "+r.arg);
			}
			from->flush();
			if(!copy_save(from->m_save->path(), to)){
				log_e(MODULE, "Could not copy %s into %s", cs(from->m_name),
						cs(to));
				return refuse("Could not copy the plan");
			}
			plan->m_store->set("meta/branch_point",
					itos((int64_t)time(nullptr))+" "+from->m_name);
			said = user+" set the branch point"+(from == plan ? ss_() :
					" from the plan "+from->m_name);
		} else {
			return;
		}
		log_i(MODULE, "%s (%s)", cs(said), cs(plan->m_name));
		plan->m_ghost_read = false;
		send_ghost(plan);
		send_to_plan(plan->m_name, "fp:chat", pack("*** "+said));
	}

	// **A plan's backups, to look at** ([FP_BACKUPS], user 2026-09-30):
	// for anyone who may read the plan, since a reader is as likely to be
	// the one who finds it broken. One opens as a plan of its own, a copy
	// of the backup that everyone in reads and nobody edits, gone when it
	// closes; Copy this plan makes a plan of it to keep.

	// The plan a peer's backups are of: the one they are in, or the one
	// the backup they are in is of
	Plan* backups_plan(network::PeerId peer)
	{
		Plan *plan = plan_of(peer);
		if(!plan)
			return nullptr;
		if(plan->m_backup_of.empty())
			return plan;
		return open_plan(plan->m_backup_of, false);
	}

	struct BackupRow
	{
		ss_ id;
		ss_ label;
		template<class Archive>
		void serialize(Archive &archive){
			archive(id, label);
		}
	};

	void on_backups(const network::Packet &packet)
	{
		Plan *plan = backups_plan(packet.sender);
		if(!plan || peer_role(packet.sender).empty())
			return;
		const int64_t now = (int64_t)time(nullptr);
		sv_<BackupRow> rows;
		for(int64_t id : Plan::list_backups(plan->m_save->path())){
			BackupRow r;
			r.id = itos(id);
			r.label = backup_label(id, now);
			rows.push_back(r);
		}
		send(packet.sender, "fp:backups", pack(std::make_pair(plan->m_name,
				rows)));
	}

	void on_open_backup(const network::Packet &packet)
	{
		ss_ id_s;
		Plan *of = backups_plan(packet.sender);
		if(!of || peer_role(packet.sender).empty() || !unpack(packet.data, id_s))
			return;
		auto refuse = [&](const ss_ &why){
			send(packet.sender, "fp:open_result", pack(why));
		};
		const ss_ path = of->m_save->path();
		int64_t id = 0;
		for(int64_t b : Plan::list_backups(path))
			if(itos(b) == id_s)
				id = b;
		if(id == 0)
			return refuse("There is no such backup");
		const ss_ name = "_backup-"+of->m_name+"-"+itos(id);
		Plan *view = nullptr;
		auto it = m_plans.find(name);
		if(it != m_plans.end()){
			view = it->second.get();
		} else {
			// Beside the plans, as a copy is, with the plan's pictures
			namespace fs = interface::fs;
			const size_t slash = path.find_last_of("/\\");
			const ss_ to = (slash == ss_::npos ? ss_(".") : path.substr(0, slash))+
					"/"+name;
			const ss_ from = Plan::backup_dir(path, id);
			fs::remove_all(to);
			fs::create_directories(to+"/images");
			bool ok = fs::copy_file(from+"/save.sqlite", to+"/save.sqlite");
			if(fs::path_exists(from+"/save.sqlite-wal"))
				ok = fs::copy_file(from+"/save.sqlite-wal",
						to+"/save.sqlite-wal") && ok;
			for(const fs::Node &n : fs::list_directory(path+"/images"))
				if(!n.is_directory)
					ok = fs::copy_file(path+"/images/"+n.name,
							to+"/images/"+n.name) && ok;
			up_<Plan> plan(new Plan(m_server, name));
			plan->m_backup_of = of->m_name;
			plan->m_backup_id = id;
			if(ok){
				storage::access(m_server, [&](storage::Interface *istorage){
					plan->m_save = istorage->open(name);
				});
			}
			if(plan->m_save){
				plan->m_store = plan->m_save->store("main");
				if(!plan->load()){
					close_save(plan.get());
					plan->m_save = nullptr;
				}
			}
			if(!plan->m_save){
				log_e(MODULE, "Could not open the backup %s", cs(name));
				fs::remove_all(to);
				return refuse("Could not open the backup");
			}
			plan->find_images();
			view = plan.get();
			m_plans[name] = std::move(plan);
			log_i(MODULE, "%s opened the backup %s", cs(m_peers[packet.sender].name),
					cs(name));
		}
		refuse("");
		enter_plan(packet.sender, view);
		send_plans_to_idle();
	}

	// **A backup put back as the plan** (user, 2026-09-30), by someone who
	// may edit the plan, from the backup they are looking at: everyone
	// stays on the one plan rather than moving to a copy. The plan as it
	// was goes into a backup first, so a restore can be taken back the same
	// way; its members, owner and pictures stay. Everyone in it gets it
	// again, as a new join does.
	void on_restore_backup(const network::Packet &packet)
	{
		Plan *view = plan_of(packet.sender);
		if(!view || view->m_backup_of.empty())
			return;
		const ss_ user = m_peers[packet.sender].name;
		auto refuse = [&](const ss_ &why){
			send(packet.sender, "fp:open_result", pack(why));
		};
		if(!role_edits(role_in(plan_meta(view->m_backup_of), user)))
			return refuse("You cannot edit "+view->m_backup_of);
		Plan *plan = open_plan(view->m_backup_of, false);
		if(!plan)
			return refuse("Could not open "+view->m_backup_of);
		plan->flush();
		plan->backup(plan->m_save->path());
		for(auto &pair : plan->m_ents)
			if(!view->m_ents.count(pair.first))
				plan->m_dirty.insert(pair.first);
		for(auto &pair : plan->m_voxels)
			if(!view->m_voxels.count(pair.first))
				plan->m_voxels_dirty.insert(pair.first);
		plan->m_ents = view->m_ents;
		for(auto &pair : plan->m_ents)
			plan->m_dirty.insert(pair.first);
		plan->m_voxels = view->m_voxels;
		for(auto &pair : plan->m_voxels)
			plan->m_voxels_dirty.insert(pair.first);
		// Ids on from both, so nothing new takes one an undo remembers
		plan->m_next_id = std::max(plan->m_next_id, view->m_next_id);
		plan->m_locks.clear();
		plan->flush();
		const ss_ label = backup_label(view->m_backup_id, (int64_t)time(nullptr));
		log_i(MODULE, "%s restored %s to its backup %s", cs(user),
				cs(plan->m_name), cs(itos(view->m_backup_id)));
		const ss_ why = user+" restored the plan to its backup of "+label;
		for(auto &pair : m_peers){
			if(pair.second.plan != plan->m_name || pair.first == packet.sender)
				continue;
			pair.second.plan.clear();
			send(pair.first, "fp:closed", pack(why));
			enter_plan(pair.first, plan);
		}
		refuse("");
		send(packet.sender, "fp:closed", pack(why));
		enter_plan(packet.sender, plan);
		send_plans_to_idle();
	}

	// **A plan as a file** ([FP_EXPORT] 2), for anyone in it: from the plan
	// as it is in memory, so its database is not touched, with the pictures
	// its images use
	struct ExportResult
	{
		ss_ error;
		ss_ name; // the plan's
		ss_ file;

		template<class Archive>
		void serialize(Archive &archive){
			archive(error, name, file);
		}
	};

	void on_export(const network::Packet &packet)
	{
		Plan *plan = plan_of(packet.sender);
		if(!plan || !spend_msg(packet.sender, 100))
			return;
		PlanFile f;
		f.magic = EXPORT_MAGIC;
		f.format = EXPORT_FORMAT;
		f.schema = SCHEMA_VERSION;
		set_<ss_> used;
		for(auto &pair : plan->m_ents){
			f.ents.push_back(pair.second);
			auto file = pair.second.strs.find("file");
			if(pair.second.type == "image" && file != pair.second.strs.end())
				used.insert(file->second);
			// [FP_IMAGE_MATERIAL] and the image materials' pictures
			auto pic = pair.second.strs.find("image");
			if(pair.second.type == "palette" && pic != pair.second.strs.end())
				used.insert(pic->second);
			// [FP_FURNITURE_GLB] and the furniture's models
			auto model = pair.second.strs.find("model");
			if(pair.second.type == "definition" && model != pair.second.strs.end())
				used.insert(model->second);
		}
		for(auto &pair : plan->m_voxels)
			if(plan->m_ents.count(pair.first) && !pair.second.empty())
				f.voxels[pair.first] = pair.second;
		for(const ss_ &name : plan->m_images){
			if(!used.count(name))
				continue;
			std::ifstream is(plan->m_save->path()+"/images/"+name,
					std::ios::binary);
			std::ostringstream data;
			data<<is.rdbuf();
			if(!is.good() && !is.eof())
				continue;
			f.images.push_back(ExportImage{name, data.str()});
		}
		ExportResult r;
		r.name = plan->m_name;
		r.file = pack(f);
		log_i(MODULE, "%s exported the plan %s (%zu bytes)",
				cs(m_peers[packet.sender].name), cs(plan->m_name), r.file.size());
		send(packet.sender, "fp:export_data", pack(r));
	}

	// **A plan from a file** ([FP_EXPORT] 3), for anyone logged in, as a new
	// plan of theirs. Nothing in the file is taken on trust: the entities go
	// through apply(), as every edit does, the voxels through the checks an
	// edit's do, and the pictures are checked for what they claim to be.
	// Anything refused leaves no plan behind.
	struct ImportRequest
	{
		ss_ name;
		ss_ file;

		template<class Archive>
		void serialize(Archive &archive){
			archive(name, file);
		}
	};

	void on_import(const network::Packet &packet)
	{
		auto it = m_peers.find(packet.sender);
		if(it == m_peers.end() || it->second.name.empty())
			return;
		const ss_ user = it->second.name;
		auto refuse = [&](const ss_ &why){
			send(packet.sender, "fp:open_result", pack(why));
		};
		if(it->second.op_budget < 0)
			return refuse("Too many operations; slow down");
		ImportRequest req;
		if(packet.data.size() > MAX_IMPORT_BYTES)
			return refuse("The file is over "+itos(MAX_IMPORT_BYTES >> 20)+
					" MiB");
		if(!unpack(packet.data, req))
			return;
		if(!valid_plan_name(req.name))
			return refuse("\""+req.name+"\" is not a name a plan can have");
		if(name_taken(req.name))
			return refuse("There is a plan called \""+req.name+"\" already");
		const ss_ full = plan_refusal(user, req.file.size());
		if(!full.empty())
			return refuse(full);
		PlanFile f;
		if(!unpack(req.file, f) || f.magic != EXPORT_MAGIC)
			return refuse("That is not a plan file");
		if(f.format != EXPORT_FORMAT)
			return refuse("That plan file is of another format ("+
					itos(f.format)+")");
		// simplified: the same schema only; an older one needs load()'s
		// migrations applied to the file
		if(f.schema != SCHEMA_VERSION)
			return refuse("That plan file is from another version (schema "+
					itos(f.schema)+", here "+itos(SCHEMA_VERSION)+")");
		if(f.images.size() > MAX_IMPORT_IMAGES)
			return refuse("The file has over "+itos(MAX_IMPORT_IMAGES)+
					" pictures");
		set_<ss_> image_names;
		std::map<ss_, size_t> model_tris;
		uint64_t pixels = 0;
		size_t mat_files = 0;
		for(const ExportImage &im : f.images){
			if(!valid_image_name(im.name) || !image_names.insert(im.name).second
					|| im.data.size() > MAX_IMAGE_BYTES ||
					!image_matches_name(im.name, im.data))
				return refuse("The file has a picture that a plan cannot "
						"use");
			// [FP_IMAGE_MATERIAL] An image material's checked as an upload
			// is, stripped as one is and named by its bytes as one is, and
			// all of them within what uploads may make
			int32_t w = 0, h = 0, avg;
			if(material_image_name(im.name) && (image_stripped(im.data) != im.data
					|| !image_refusal(im.data, w, h, avg).empty() ||
					material_image_file(im.data) != im.name))
				return refuse("The file has an image material's picture that "
						"a plan cannot use");
			// [FP_FURNITURE_GLB] A model's as an upload's result is, and
			// named by its bytes
			size_t tris = 0;
			if(model_file_name(im.name) && (!model_refusal(im.data, tris).empty() ||
					model_file(im.data) != im.name))
				return refuse("The file has a furniture model that a plan "
						"cannot use");
			if(model_file_name(im.name))
				model_tris[im.name] = tris;
			pixels += (uint64_t)w * h;
			mat_files += material_image_name(im.name);
		}
		if(pixels > MAX_MAT_IMAGE_PIXELS || mat_files > MAX_MAT_IMAGE_FILES)
			return refuse("The file's image materials' pictures are over what "
					"a plan may have");
		// [FP_FURNITURE_GLB] and its models' triangles, each definition's
		uint64_t plan_tris = 0;
		for(const Entity &e : f.ents){
			auto m = e.strs.find("model");
			if(e.type == "definition" && m != e.strs.end() && !m->second.empty())
				plan_tris += model_tris.count(m->second) ? model_tris[m->second] : 0;
		}
		if(plan_tris > MAX_PLAN_TRIS)
			return refuse("The file's furniture models have "+itos((int)plan_tris)+
					" triangles; "+itos((int)MAX_PLAN_TRIS)+" at most");

		// [FP_LIGHTS_ELEC] An old file's switches, as load() migrates them,
		// and its instances' `lamps` lists dropped (empty but on every one).
		// (ids under 2^30 leave the migration's new ids room in an int32)
		{
			std::map<int32_t, Entity> ents;
			std::map<int32_t, sv_<int32_t>> lamps;
			int32_t next = 1;
			for(const Entity &e : f.ents){
				if(e.id <= 0 || e.id > (1 << 30) || ents.count(e.id))
					return refuse("The file's entity ids are not valid");
				Entity &c = ents[e.id] = e;
				old_el_look(c);
				next = std::max(next, e.id + 1);
				auto l = c.lists.find("lamps");
				if(c.type == "instance" && l != c.lists.end()){
					lamps[e.id] = l->second;
					c.lists.erase(l);
				}
			}
			migrate_switches(ents, lamps, next);
			f.ents.clear();
			for(auto &pair : ents)
				f.ents.push_back(pair.second);
		}
		// [FP_MULTI_BOARD] A board whose number another of its building's
		// has renumbered the lowest free in its building, logged; the View
		// panel's one-circuit filter (an old id) back to all
		{
			std::map<int32_t, ss_> group;
			for(const Entity &e : f.ents)
				if(e.type == "layout" && e.strs.count("group"))
					group[e.id] = e.strs.at("group");
			auto iv = [](const Entity &e, const char *k){
				auto it = e.ints.find(k);
				return it == e.ints.end() ? 1 : it->second;
			};
			// (each building's numbers, the lowest free one its clash's)
			std::set<std::pair<ss_, int32_t>> taken, seen;
			for(const Entity &e : f.ents)
				if(e.type == "ebox" && iv(e, "role") == EB_BOARD)
					taken.insert({group[iv(e, "layout")], iv(e, "number")});
			for(Entity &e : f.ents){
				if(e.type == "settings" && e.ints.count("el_circuit") &&
						iv(e, "el_circuit") > 999)
					e.ints["el_circuit"] = 0;
				if(e.type != "ebox" || iv(e, "role") != EB_BOARD)
					continue;
				const ss_ &g = group[iv(e, "layout")];
				int32_t n = iv(e, "number");
				if(!seen.insert({g, n}).second){
					int32_t k = 1;
					while(taken.count({g, k}))
						k++;
					log_i(MODULE, "Import: board %i's number %i taken in its "
							"building, made %i", e.id, n, k);
					e.ints["number"] = k;
					taken.insert({g, k});
					seen.insert({g, k});
				}
			}
		}
		// The ops: every entity made, and then its references set, since
		// apply() resolves a placeholder when it meets it. The file's ids
		// become placeholders; a singleton is set on the new plan's own.
		sv_<Op> makes, refs;
		set_<int32_t> ids;
		for(const Entity &e : f.ents){
			const TypeSchema *sc = find_schema(e.type);
			if(!sc)
				return refuse("The file has an entity of an unknown type");
			if(e.id <= 0 || !ids.insert(e.id).second)
				return refuse("The file's entity ids are not valid");
			Op make;
			make.op = sc->singleton ? 1 : 0;
			make.ent.id = -e.id;
			make.ent.type = e.type;
			make.ent.strs = e.strs;
			Op ref;
			ref.op = 1;
			ref.ent.id = -e.id;
			for(auto &pair : e.ints){
				const IntField *field = nullptr;
				for(const IntField &ff : sc->ints)
					if(pair.first == ff.name)
						field = &ff;
				if(!field || !field->ref){
					make.ent.ints[pair.first] = pair.second;
				} else if(pair.second < 0){
					return refuse("The file's references are not valid");
				} else {
					ref.ent.ints[pair.first] = -pair.second;
				}
			}
			for(auto &pair : e.lists){
				const ListField *field = nullptr;
				for(const ListField &ff : sc->lists)
					if(pair.first == ff.name)
						field = &ff;
				if(!field || !field->ref){
					make.ent.lists[pair.first] = pair.second;
					continue;
				}
				sv_<int32_t> &list = ref.ent.lists[pair.first];
				for(int32_t v : pair.second){
					if(v <= 0)
						return refuse("The file's references are not valid");
					list.push_back(-v);
				}
			}
			if(sc->singleton && (!ref.ent.ints.empty() ||
					!ref.ent.lists.empty()))
				return refuse("The file's references are not valid");
			makes.push_back(make);
			if(!ref.ent.ints.empty() || !ref.ent.lists.empty())
				refs.push_back(ref);
		}

		Plan *plan = open_plan(req.name, true);
		if(!plan)
			return refuse("Could not make the plan "+req.name);
		auto discard = [&](const ss_ &why){
			log_i(MODULE, "%s's import as %s refused: %s", cs(user),
					cs(req.name), cs(why));
			close_plan(req.name);
			storage::access(m_server, [&](storage::Interface *istorage){
				istorage->remove(req.name);
			});
			refuse(why);
		};
		// [FP_FURNITURE_GLB] The file's models, which its definitions may
		// name (written to images/ after them)
		plan->m_model_tris.insert(model_tris.begin(), model_tris.end());
		// What a new plan starts with goes, the file's own taking its place
		sv_<Op> ops;
		for(auto &pair : plan->m_ents){
			if(find_schema(pair.second.type)->singleton)
				continue;
			Op del;
			del.op = 2;
			del.ent.id = pair.first;
			ops.push_back(del);
		}
		for(Op &op : makes){
			if(op.op == 1){
				Entity *single = plan->find_singleton(op.ent.type);
				if(!single)
					return discard("The plan has no "+op.ent.type);
				op.ent.id = single->id;
			}
			ops.push_back(op);
		}
		ops.insert(ops.end(), refs.begin(), refs.end());
		std::map<int32_t, int32_t> placeholders;
		set_<int32_t> changed, deleted;
		ss_ err = plan->apply(ops, placeholders, changed, deleted);
		m_peers[packet.sender].op_budget -= plan->m_check_work / CHECK_WORK_AN_OP;
		if(!err.empty())
			return discard("The plan in the file is not valid: "+err);

		for(auto &vol : f.voxels){
			auto def = placeholders.find(-vol.first);
			auto e = def == placeholders.end() ? plan->m_ents.end() :
					plan->m_ents.find(def->second);
			if(vol.first <= 0 || e == plan->m_ents.end() ||
					e->second.type != "definition" ||
					e->second.ints["kind"] != DK_VOXEL)
				return discard("The file has voxels for a missing voxel "
						"volume");
			if(vol.second.size() > MAX_VOXELS)
				return discard("A voxel volume in the file is too big");
			std::map<int32_t, int32_t> cells;
			for(auto &c : vol.second){
				auto m = c.second > 0 ? placeholders.find(-c.second) :
						placeholders.end();
				auto p = m == placeholders.end() ? plan->m_ents.end() :
						plan->m_ents.find(m->second);
				if(!valid_voxel_key(c.first) || p == plan->m_ents.end() ||
						p->second.type != "palette")
					return discard("The file's voxels are not valid");
				cells[c.first] = m->second;
			}
			plan->m_voxels[def->second] = cells;
			plan->m_voxels_dirty.insert(def->second);
		}

		const ss_ images = plan->m_save->path()+"/images";
		interface::fs::create_directories(images);
		for(const ExportImage &im : f.images){
			std::ofstream os(images+"/"+im.name, std::ios::binary);
			os.write(im.data.data(), im.data.size());
			if(!os.good())
				return discard("Could not write the plan's pictures");
		}
		plan->find_images();
		plan->m_store->set("meta/owner", user);
		plan->flush();
		usage_add(req.name, user, plan->bytes());
		log_i(MODULE, "%s imported the plan %s: %zu entities, %zu voxel volumes,"
				" %zu pictures", cs(user), cs(req.name), f.ents.size(),
				f.voxels.size(), f.images.size());
		refuse("");
		enter_plan(packet.sender, plan);
		send_plans_to_idle();
	}

	// A plan's members ([FP_PLANS] 5), its owner's and an admin's: the
	// accounts with a role here -- not every account, which with open
	// registration is everyone's name to anyone who makes a plan
	// ([FP_GROUPS]) -- and the groups it is shared with
	struct MemberRow
	{
		ss_ name;
		ss_ role;
		template<class Archive>
		void serialize(Archive &archive){
			archive(name, role);
		}
	};

	struct MembersInfo
	{
		ss_ plan;
		ss_ owner;
		ss_ groups; // "name (can read), ..."
		sv_<MemberRow> members;
		template<class Archive>
		void serialize(Archive &archive){
			archive(plan, owner, groups, members);
		}
	};

	void send_members(network::PeerId peer)
	{
		Plan *plan = plan_of(peer);
		if(!plan)
			return;
		PlanMeta m = read_meta(plan->m_store, plan->m_name);
		MembersInfo info;
		info.plan = plan->m_name;
		info.owner = m.owner;
		for(auto &pair : m_groups){
			auto share = pair.second.shares.find(plan->m_name);
			if(share != pair.second.shares.end())
				info.groups += (info.groups.empty() ? "" : ", ")+
						pair.second.name+(share->second == "editor" ?
						" (can edit)" : " (can read)");
		}
		for(auto &pair : m.roles){
			MemberRow row;
			row.name = pair.first;
			row.role = pair.second;
			info.members.push_back(row);
		}
		send(peer, "fp:members", pack(info));
	}

	// Everyone in the plan, after its members changed: what they may do, and
	// for those who manage it the list
	void plan_rights_changed(Plan *plan)
	{
		// The plan's peers, and those in one of its backups: a backup view
		// answers to the plan's rights too (peer_role), and a reader
		// taken off the plan stayed in its backups ([SECURITY_RUN_1])
		const ss_ backups = "_backup-"+plan->m_name+"-";
		for(auto &pair : m_peers){
			const ss_ &in = pair.second.plan;
			if((in != plan->m_name && in.compare(0, backups.size(), backups) != 0)
					|| pair.second.name.empty())
				continue;
			const ss_ role = peer_role(pair.first);
			if(role.empty()){
				to_plans(pair.first, "You no longer have access to this plan");
				continue;
			}
			send_privs(pair.first);
			if(role_manages(role))
				send_members(pair.first);
		}
		send_plans_to_idle();
	}

	void on_plan_admin(const network::Packet &packet)
	{
		AdminRequest r;
		Plan *plan = plan_of(packet.sender);
		if(!plan || !role_manages(peer_role(packet.sender)) ||
				!unpack(packet.data, r))
			return;
		const ss_ by = m_peers[packet.sender].name;
		auto result = [&](const ss_ &text){
			send(packet.sender, "fp:admin_result", pack(text));
		};
		bool exists = false;
		accounts::access(m_server, [&](accounts::Interface *i){
			exists = i->exists(r.name);
		});
		if(r.cmd == "list"){
			// The page as it opens: accounts made since they entered
			return send_members(packet.sender);
		} else if(r.cmd == "role"){
			if(!exists)
				return result("No account "+r.name);
			if(r.arg != "" && r.arg != "editor" && r.arg != "viewer")
				return result("No such role");
			if(r.arg.empty())
				plan->m_store->remove("role/"+r.name);
			else
				plan->m_store->set("role/"+r.name, r.arg);
			log_i(MODULE, "%s made %s %s in %s", cs(by), cs(r.name),
					r.arg.empty() ? "no member" : cs(r.arg), cs(plan->m_name));
			result("");
		} else if(r.cmd == "delete"){
			const ss_ name = plan->m_name;
			const PlanMeta gone = plan_meta(name);
			usage_remove(name, gone.owner, gone.bytes);
			for(auto &pair : m_peers)
				if(pair.second.plan == name)
					to_plans(pair.first, "The plan was deleted by "+by);
			close_plan(name);
			storage::access(m_server, [&](storage::Interface *istorage){
				istorage->remove(name);
				istorage->remove(bp_name(name));
			});
			log_i(MODULE, "%s deleted the plan %s", cs(by), cs(name));
			drop_stars(name);
			for(auto &pair : m_groups)
				if(pair.second.shares.erase(name))
					save_group(pair.first);
			send_groups_all();
			send_plans_to_idle();
			return;
		} else {
			return;
		}
		plan_rights_changed(plan);
	}

	// Storage ([FP_GROUPS]): what a user's plans take, against USER_BYTES

	// What the plans take, by owner, and how many each owns; with the
	// server's total, which [FP_ABUSE]'s budget is of.
	// simplified: kept for USAGE_KEEP_S, so that a stream of edits does
	// not open every closed plan each time; a user can go that much over
	static constexpr int64_t USAGE_KEEP_S = 10;
	struct Usage
	{
		int64_t at = -USAGE_KEEP_S;
		std::map<ss_, uint64_t> bytes;
		std::map<ss_, size_t> plans;
		uint64_t total = 0;
		std::map<ss_, ss_> owner; // plan -> its owner
	} m_usage;

	const Usage& usage_all()
	{
		const int64_t now = (int64_t)time(nullptr);
		if(now - m_usage.at < USAGE_KEEP_S)
			return m_usage;
		Usage u;
		u.at = now;
		for(const ss_ &name : plan_names()){
			PlanMeta m = plan_meta(name);
			u.bytes[m.owner] += m.bytes;
			u.plans[m.owner]++;
			u.total += m.bytes;
			u.owner[name] = m.owner;
		}
		u.bytes.erase("");
		m_usage = u;
		accounts::access(m_server, [&](accounts::Interface *i){
			i->report_storage("floorplanner", m_usage.bytes);
		});
		return m_usage;
	}

	// A plan made or gone, in the cache at once: a burst inside
	// USAGE_KEEP_S went past MAX_PLANS and USER_BYTES, and a refresh for
	// each change is every plan opened again ([SECURITY_RUN_3])
	void usage_add(const ss_ &plan, const ss_ &user, uint64_t bytes)
	{
		if((int64_t)time(nullptr) - m_usage.at >= USAGE_KEEP_S){
			usage_all(); // read from the plans, the new one with them
			return;
		}
		m_usage.plans[user]++;
		m_usage.bytes[user] += bytes;
		m_usage.total += bytes;
		m_usage.owner[plan] = user;
	}

	void usage_remove(const ss_ &plan, const ss_ &user, uint64_t bytes)
	{
		if(!m_usage.owner.erase(plan))
			return;
		if(m_usage.plans[user])
			m_usage.plans[user]--;
		m_usage.bytes[user] -= std::min(m_usage.bytes[user], bytes);
		m_usage.total -= std::min(m_usage.total, bytes);
	}

	// A plan's bytes changed outside an edit ([FP_IMAGE_MATERIAL]'s pictures
	// stored or gone), in the cache at once: a quota checked right after
	// counted the old bytes
	void usage_change(const ss_ &user, int64_t delta)
	{
		if(user.empty())
			return;
		uint64_t &b = m_usage.bytes[user];
		const uint64_t d = (uint64_t)std::abs(delta);
		b = delta < 0 ? b - std::min(b, d) : b + d;
		m_usage.total = delta < 0 ? m_usage.total - std::min(m_usage.total, d) :
				m_usage.total + d;
	}

	uint64_t usage(const ss_ &user)
	{
		const Usage &u = usage_all();
		auto it = u.bytes.find(user);
		return it == u.bytes.end() ? 0 : it->second;
	}

	int level_of(const ss_ &user)
	{
		int lv = accounts::LV_NEW;
		accounts::access(m_server, [&](accounts::Interface *i){
			lv = i->level(user);
		});
		return lv;
	}

	// [FP_ABUSE] 3: why `user` may not make another plan, "" when they may
	ss_ plan_refusal(const ss_ &user, uint64_t more = 0)
	{
		if(!is_admin(user)){
			const Usage &u = usage_all();
			auto it = u.plans.find(user);
			if(it != u.plans.end() && it->second >= MAX_PLANS)
				return "You have "+itos((int)MAX_PLANS)+" plans, the most allowed: "
						"delete one first";
		}
		return over_limit(user, more);
	}

	// Why `user` may not take `more` bytes: "" when they may
	ss_ over_limit(const ss_ &user, uint64_t more = 0)
	{
		if(is_admin(user))
			return "";
		// [FP_ABUSE] 3: the server's budget, for an untrusted account
		if(level_of(user) < accounts::LV_MEMBER){
			uint64_t budget = 0;
			accounts::access(m_server, [&](accounts::Interface *i){
				budget = i->storage_budget();
			});
			if(usage_all().total + more > budget)
				return "This server's storage for new accounts is full: "
						"nothing more can be saved until the account is trusted";
		}
		const uint64_t used = usage(user);
		if(used + more <= USER_BYTES)
			return "";
		using interface::format_bytes;
		return "Your plans use "+format_bytes(used)+" of the "+
				format_bytes(USER_BYTES)+" each user has"+(more ?
				", and this takes "+format_bytes(more) : ss_())+
				": delete something first";
	}

	// A batch that makes something, or voxels added, in a plan whose owner
	// is past the limit; changing and deleting go on
	ss_ grows_past_limit(Plan &plan, const sv_<Op> &ops, size_t voxels_added)
	{
		bool grows = voxels_added > 0;
		for(const Op &op : ops)
			grows |= op.op == 0;
		if(!grows)
			return "";
		ss_ owner;
		plan.m_store->get("meta/owner", owner);
		if(owner.empty())
			return "";
		const ss_ why = over_limit(owner);
		if(why.empty())
			return "";
		return "Nothing more can be added to "+owner+"'s plan, only changed "
				"or deleted: "+why;
	}

	// Groups ([FP_GROUPS])

	void load_groups()
	{
		storage::Store *store = m_groups_save->store("main");
		ss_ v;
		if(store->get("next", v))
			m_next_group = std::max(1, atoi(v.c_str()));
		for(const ss_ &key : store->list("g/")){
			Group g;
			if(store->get(key, v) && unpack(v, g))
				m_groups[atoi(key.substr(2).c_str())] = g;
		}
		for(auto &pair : m_groups){
			GroupMore more;
			if(store->get("m/"+itos(pair.first), v) && unpack(v, more))
				m_more[pair.first] = more;
		}
		log_i(MODULE, "%zu groups", m_groups.size());
	}

	void save_group(int32_t id)
	{
		storage::Store *store = m_groups_save->store("main");
		auto it = m_groups.find(id);
		if(it == m_groups.end()){
			store->remove("g/"+itos(id));
			store->remove("m/"+itos(id));
			m_more.erase(id);
		} else {
			store->set("g/"+itos(id), pack(it->second));
			store->set("m/"+itos(id), pack(m_more[id]));
		}
	}

	// [FP_ABUSE] 1: a group is trusted when every admin of it is, and its
	// maker: an untrusted maker made a trusted member an admin without
	// asking them, stepped down, and its own edits counted
	// ([SECURITY_RUN_3])
	bool group_trusted(int32_t id)
	{
		const Group &g = m_groups[id];
		auto more = m_more.find(id);
		if(more != m_more.end() && !more->second.creator.empty() &&
				level_of(more->second.creator) < accounts::LV_MEMBER)
			return false;
		for(auto &m : g.members)
			if(m.second == "admin" && level_of(m.first) < accounts::LV_MEMBER)
				return false;
		return true;
	}

	// An edit saved by `user`: a calendar day of TRUST_DAYS, while they
	// are in a trusted group, and on the last of them they are trusted
	void note_edit(const ss_ &user)
	{
		const int64_t day = calendar_s() / 86400;
		auto it = m_edit_day.find(user);
		if(it != m_edit_day.end() && it->second == day)
			return;
		m_edit_day[user] = day;
		if(level_of(user) >= accounts::LV_MEMBER)
			return;
		bool in_trusted = false;
		for(auto &pair : m_groups)
			if(pair.second.members.count(user) && group_trusted(pair.first))
				in_trusted = true;
		if(!in_trusted)
			return;
		storage::Store *store = m_groups_save->store("main");
		ss_ v;
		int64_t last = -1;
		int days = 0;
		if(store->get("days/"+user, v))
			sscanf(v.c_str(), "%lld %d", (long long*)&last, &days);
		if(last == day)
			return;
		days++;
		store->set("days/"+user, itos(day)+" "+itos(days));
		log_i(MODULE, "%s edited on a day in a trusted group (%i of %i)",
				cs(user), days, TRUST_DAYS);
		if(days < TRUST_DAYS)
			return;
		ss_ why;
		accounts::access(m_server, [&](accounts::Interface *i){
			why = i->set_level(user, accounts::LV_MEMBER);
		});
		if(!why.empty()){
			log_w(MODULE, "%s could not be trusted: %s", cs(user), cs(why));
			return;
		}
		store->remove("days/"+user);
		log_i(MODULE, "%s is trusted: edits on %i days in a trusted group",
				cs(user), TRUST_DAYS);
		send_groups_all();
	}

	// Invites made by `user` this calendar day, and one more counted
	int invites_today(const ss_ &user, bool count)
	{
		storage::Store *store = m_groups_save->store("main");
		const int64_t day = calendar_s() / 86400;
		ss_ v;
		long long last = -1;
		int n = 0;
		if(store->get("invday/"+user, v))
			sscanf(v.c_str(), "%lld %d", &last, &n);
		if(last != day)
			n = 0;
		if(count)
			store->set("invday/"+user, itos(day)+" "+itos(++n));
		return n;
	}

	struct GroupRow
	{
		int32_t id = 0;
		ss_ name;
		ss_ role; // the user's: admin or member
		std::map<ss_, ss_> members;
		sv_<ss_> invites; // for its admins
		sv_<std::pair<ss_, std::pair<ss_, ss_>>> shares; // plan, owner, role
		// [FP_ABUSE] 1: whether it is, and its members who are not
		uint8_t trusted = 0;
		sv_<ss_> untrusted;
		template<class Archive>
		void serialize(Archive &archive){
			archive(id, name, role, members, invites, shares, trusted,
					untrusted);
		}
	};
	struct InviteRow
	{
		int32_t id = 0;
		ss_ name;
		ss_ by;
		template<class Archive>
		void serialize(Archive &archive){
			archive(id, name, by);
		}
	};
	struct GroupsInfo
	{
		sv_<GroupRow> groups;
		sv_<InviteRow> invites; // to this user
		sv_<ss_> own_plans;
		int32_t used_kib = 0;
		int32_t limit_kib = 0; // 0: none (the admin)
		template<class Archive>
		void serialize(Archive &archive){
			archive(groups, invites, own_plans, used_kib, limit_kib);
		}
	};

	// A user's groups, the invites to them, their plans to share and their
	// storage
	void send_groups(network::PeerId peer)
	{
		const ss_ user = m_peers[peer].name;
		if(user.empty())
			return;
		GroupsInfo info;
		// From the usage cache: opening every plan for each peer after each
		// group's change held the server for seconds ([SECURITY_RUN_3])
		std::map<ss_, ss_> owners = usage_all().owner;
		for(auto &pair : owners)
			if(pair.second == user)
				info.own_plans.push_back(pair.first);
		for(auto &pair : m_groups){
			const Group &g = pair.second;
			auto inv = g.invites.find(user);
			if(inv != g.invites.end()){
				InviteRow i;
				i.id = pair.first;
				i.name = g.name;
				i.by = inv->second;
				info.invites.push_back(i);
			}
			auto me = g.members.find(user);
			if(me == g.members.end())
				continue;
			GroupRow row;
			row.id = pair.first;
			row.name = g.name;
			row.role = me->second;
			row.members = g.members;
			if(me->second == "admin")
				for(auto &i : g.invites)
					row.invites.push_back(i.first);
			for(auto &sh : g.shares)
				row.shares.push_back(std::make_pair(sh.first,
						std::make_pair(owners[sh.first], sh.second)));
			row.trusted = group_trusted(pair.first);
			for(auto &m : g.members)
				if(level_of(m.first) < accounts::LV_MEMBER)
					row.untrusted.push_back(m.first);
			info.groups.push_back(row);
		}
		const bool admin = is_admin(user);
		info.used_kib = (int32_t)std::min<uint64_t>(usage(user) / 1024,
				INT32_MAX);
		info.limit_kib = admin ? 0 : (int32_t)(USER_BYTES / 1024);
		send(peer, "fp:groups", pack(info));
	}

	// After a group changed: each user's view of theirs, and everyone in a
	// plan checked again, since a share or a membership changes roles
	// simplified: everyone online, each their own; a server with many
	// users would send to the group's members only
	void send_groups_all()
	{
		for(auto &pair : m_peers)
			send_groups(pair.first);
		for(auto &pair : m_peers){
			const ss_ &in = pair.second.plan;
			if(in.empty() || pair.second.name.empty())
				continue;
			const ss_ role = peer_role(pair.first);
			if(role.empty()){
				to_plans(pair.first, "You no longer have access to this plan");
				continue;
			}
			send_privs(pair.first);
			if(role_manages(role))
				send_members(pair.first);
		}
		send_plans_to_idle();
	}

	struct GroupRequest
	{
		ss_ cmd;
		int32_t group = 0;
		ss_ name; // a user's or a plan's
		ss_ arg;
		template<class Archive>
		void serialize(Archive &archive){
			archive(cmd, group, name, arg);
		}
	};

	void on_group(const network::Packet &packet)
	{
		auto pit = m_peers.find(packet.sender);
		GroupRequest r;
		if(pit == m_peers.end() || pit->second.name.empty() ||
				!spend_msg(packet.sender, 5) || !unpack(packet.data, r))
			return;
		const ss_ user = pit->second.name;
		auto result = [&](const ss_ &text){
			send(packet.sender, "fp:group_result", pack(text));
		};
		if(r.cmd == "list")
			return send_groups(packet.sender);
		if(r.cmd == "create"){
			if(r.name.empty() || r.name.size() > 40 || !valid_text(r.name))
				return result("A group's name is 1 to 40 characters");
			size_t made = 0;
			for(auto &m : m_more)
				made += m.second.creator == user;
			if(made >= MAX_MADE_GROUPS && !is_admin(user))
				return result("You have made "+itos((int)MAX_MADE_GROUPS)+
						" groups, the most allowed: delete one first");
			const int32_t id = m_next_group++;
			m_groups_save->store("main")->set("next", itos(m_next_group));
			m_groups[id].name = r.name;
			m_groups[id].members[user] = "admin";
			m_more[id].creator = user;
			m_more[id].joined[user] = calendar_s();
			save_group(id);
			log_i(MODULE, "%s made the group %i (%s)", cs(user), id, cs(r.name));
			result("");
			return send_groups_all();
		}
		auto git = m_groups.find(r.group);
		if(git == m_groups.end())
			return result("There is no such group");
		Group &g = git->second;
		const int32_t id = git->first;
		GroupMore &more = m_more[id];
		auto me = g.members.find(user);
		const bool member = me != g.members.end();
		const bool admin = member && me->second == "admin";
		size_t admins = 0;
		for(auto &m : g.members)
			admins += m.second == "admin";
		// A member out: their plans' shares go with them
		auto drop_member = [&](const ss_ &who){
			g.members.erase(who);
			more.joined.erase(who);
			for(auto it = g.shares.begin(); it != g.shares.end();){
				if(plan_meta(it->first).owner == who)
					it = g.shares.erase(it);
				else
					++it;
			}
		};
		if(r.cmd == "accept" || r.cmd == "decline" || r.cmd == "block"){
			if(!g.invites.erase(user))
				return result("There is no invite to that group");
			if(r.cmd == "accept"){
				g.members[user] = "member";
				more.joined[user] = calendar_s();
			} else {
				more.declined[user] = calendar_s();
			}
			if(r.cmd == "block")
				more.blocked[user] = calendar_s();
			log_i(MODULE, "%s %s the invite to the group %i", cs(user),
					r.cmd == "accept" ? "accepted" : r.cmd == "decline" ?
					"declined" : "declined, and takes no more from", id);
		} else if(!member){
			return result("You are not in that group");
		} else if(r.cmd == "leave"){
			if(admin && admins == 1 && g.members.size() > 1)
				return result("Make another member an admin first, or delete "
						"the group");
			drop_member(user);
			log_i(MODULE, "%s left the group %i", cs(user), id);
			if(g.members.empty()){
				m_groups.erase(git);
				m_group_chat.erase(id);
				save_group(id);
				result("");
				return send_groups_all();
			}
		} else if(r.cmd == "share" || r.cmd == "unshare"){
			if(plan_meta(r.name).owner != user || !valid_plan_name(r.name))
				return result("You can share only your own plans");
			if(r.cmd == "unshare")
				g.shares.erase(r.name);
			else if(r.arg == "viewer" || r.arg == "editor")
				g.shares[r.name] = r.arg;
			else
				return result("A plan is shared to read or to edit");
			log_i(MODULE, "%s %s the plan %s in the group %i%s", cs(user),
					r.cmd == "share" ? "shared" : "unshared", cs(r.name), id,
					r.cmd == "share" ? cs(" as "+r.arg) : "");
		} else if(!admin){
			return result("Only the group's admins can do that");
		} else if(r.cmd == "invite"){
			bool exists = false;
			accounts::access(m_server, [&](accounts::Interface *i){
				exists = i->exists(r.name);
			});
			if(!exists)
				return result("No account "+r.name);
			// A member, or one invited already: nothing
			if(g.members.count(r.name) || g.invites.count(r.name))
				return result("");
			// [FP_ABUSE] 2
			auto refused = [&](const ss_ &why){
				log_i(MODULE, "%s's invite of %s to the group %i refused: %s",
						cs(user), cs(r.name), id, cs(why));
				return result(why);
			};
			if(more.blocked.count(r.name))
				return refused(r.name+" takes no invites from this group");
			auto dec = more.declined.find(r.name);
			if(dec != more.declined.end() &&
					calendar_s() - dec->second < DECLINE_WAIT_S)
				return refused(r.name+" declined an invite to this group "
						"less than "+itos((int)(DECLINE_WAIT_S / 86400))+
						" days ago");
			if(g.invites.size() >= MAX_PENDING_INVITES)
				return refused("This group has "+
						itos((int)MAX_PENDING_INVITES)+" invites waiting "
						"already");
			if(invites_today(user, false) >= MAX_INVITES_A_DAY &&
					!is_admin(user))
				return refused("You have invited "+itos(MAX_INVITES_A_DAY)+
						" today, the most allowed in a day");
			invites_today(user, true);
			more.declined.erase(r.name);
			g.invites[r.name] = user;
			log_i(MODULE, "%s invited %s to the group %i", cs(user),
					cs(r.name), id);
		} else if(r.cmd == "cancel"){
			g.invites.erase(r.name);
		} else if(r.cmd == "vouch"){
			// [FP_ABUSE] 1: an admin of a trusted group trusts a member
			if(!g.members.count(r.name))
				return result("No member "+r.name);
			if(!group_trusted(id))
				return result("Only a trusted group's admins can vouch, and a "
						"group is trusted once all its admins are");
			if(level_of(r.name) >= accounts::LV_MEMBER)
				return result(r.name+" is trusted already");
			ss_ why;
			accounts::access(m_server, [&](accounts::Interface *i){
				why = i->set_level(r.name, accounts::LV_MEMBER);
			});
			if(!why.empty())
				return result(why);
			m_groups_save->store("main")->remove("days/"+r.name);
			log_i(MODULE, "%s vouched for %s in the group %i", cs(user),
					cs(r.name), id);
		} else if(r.cmd == "remove"){
			if(r.name == user || !g.members.count(r.name))
				return result("Leave the group instead");
			drop_member(r.name);
			log_i(MODULE, "%s removed %s from the group %i", cs(user),
					cs(r.name), id);
		} else if(r.cmd == "admin"){
			auto m = g.members.find(r.name);
			if(m == g.members.end())
				return result("No member "+r.name);
			if(r.arg != "1" && m->second == "admin" && admins == 1)
				return result("A group needs at least one admin");
			m->second = r.arg == "1" ? "admin" : "member";
		} else if(r.cmd == "delete"){
			log_i(MODULE, "%s deleted the group %i (%s)", cs(user), id,
					cs(g.name));
			m_groups.erase(git);
			m_group_chat.erase(id);
			save_group(id);
			result("");
			return send_groups_all();
		} else {
			return;
		}
		save_group(id);
		result("");
		send_groups_all();
	}

	// The local user: on this machine, of a server the launcher started
	bool is_local(network::PeerId peer)
	{
		bool local = false;
		accounts::access(m_server, [&](accounts::Interface *i){
			local = i->is_local(peer);
		});
		return local;
	}

	void on_tick(const interface::TickEvent &event)
	{
		m_flush_timer += event.dtime;
		if(m_flush_timer >= 1.0f){
			m_flush_timer = 0;
			flush_all();
		}
		agents_tick(event.dtime);
		poll_model_jobs(event.dtime);
		age_model_parts(event.dtime);
		m_editing_timer += event.dtime;
		if(m_editing_timer >= 5.0f){
			m_editing_timer = 0;
			expire_editing();
		}
		for(auto it = m_agent_ops.begin(); it != m_agent_ops.end();)
			it = (it->second += OPS_PER_SECOND * event.dtime) >= OPS_BURST ?
					m_agent_ops.erase(it) : std::next(it);
		for(auto &pair : m_peers){
			pair.second.op_budget = std::min(OPS_BURST,
					pair.second.op_budget + OPS_PER_SECOND * event.dtime);
			pair.second.msg_budget = std::min(MSGS_BURST,
					pair.second.msg_budget + MSGS_PER_SECOND * event.dtime);
		}
		// Each hour a plan stays open and is changed, a backup
		const int64_t now = (int64_t)time(nullptr);
		for(auto &pair : m_plans){
			Plan &p = *pair.second;
			if(!p.m_backup_of.empty() || !p.m_save ||
					now - p.m_last_backup < BACKUP_EVERY_S)
				continue;
			p.flush();
			if(!p.m_changed)
				continue;
			p.backup(p.m_save->path());
			p.m_store->set("meta/unbacked", "0");
		}
		// A plan nobody is in is saved and closed after a while
		sv_<ss_> idle;
		for(auto &pair : m_plans){
			bool used = false;
			for(auto &peer : m_peers)
				used |= peer.second.plan == pair.first;
			pair.second->m_idle = used ? 0 : pair.second->m_idle + event.dtime;
			if(pair.second->m_idle >= PLAN_IDLE_S)
				idle.push_back(pair.first);
		}
		for(const ss_ &name : idle)
			close_plan(name);
	}

	// Peers

	void on_client_connected(const network::NewClient &client)
	{
		Peer peer;
		peer.op_budget = OPS_BURST;
		peer.msg_budget = MSGS_BURST;
		peer.address = client.info.address;
		m_peers[client.info.id] = peer;
	}

	void on_client_disconnected(const network::OldClient &client)
	{
		auto it = m_peers.find(client.info.id);
		if(it == m_peers.end())
			return;
		const ss_ name = it->second.name;
		if(it->second.camera && client.info.id == m_cam.peer){
			m_cam.peer = 0;
			m_cam.ready = false;
		}
		leave_plan(client.info.id);
		m_model_parts.erase(client.info.id);
		m_editing.erase(client.info.id);
		m_peers.erase(client.info.id);
		if(!name.empty())
			send_plans_to_idle();
	}

	void unlock_all(Plan &plan, network::PeerId peer)
	{
		for(auto it = plan.m_locks.begin(); it != plan.m_locks.end();){
			if(it->second == peer)
				it = plan.m_locks.erase(it);
			else
				++it;
		}
	}

	// Voxels

	void on_voxels(const network::Packet &packet)
	{
		Plan *plan = plan_of(packet.sender);
		if(!plan)
			return;
		Peer &peer = m_peers[packet.sender];
		VoxelEdit edit;
		std::pair<int32_t, ss_> result;
		if(!unpack(packet.data, edit)){
			result.second = "Malformed voxels";
		} else {
			result.first = edit.seq;
			result.second = check_voxels(*plan, packet.sender, edit);
		}
		if(result.second.empty()){
			peer.op_budget -= edit.sets.size() / 10.0;
			std::map<int32_t, int32_t> &voxels = plan->m_voxels[edit.def];
			for(auto &pair : edit.sets){
				if(pair.second == 0)
					voxels.erase(pair.first);
				else
					voxels[pair.first] = pair.second;
			}
			plan->m_voxels_dirty.insert(edit.def);
			note_edit(peer.name);
			// The sender's copy carries its number, as with fp:changes
			for(auto &pair : m_peers){
				if(pair.second.plan != plan->m_name || pair.second.name.empty())
					continue;
				edit.seq = pair.first == packet.sender ? result.first : -1;
				send(pair.first, "fp:voxels", pack(edit));
			}
		} else {
			log_i(MODULE, "Voxels from %s refused: %s", cs(peer.name),
					cs(result.second));
		}
		send(packet.sender, "fp:voxels_result", pack(result));
	}

	ss_ check_voxels(Plan &plan, network::PeerId sender, const VoxelEdit &edit)
	{
		if(!can_edit(sender))
			return edit_refusal(sender);
		auto it = plan.m_ents.find(edit.def);
		if(it == plan.m_ents.end() || it->second.type != "definition" ||
				it->second.ints.at("kind") != DK_VOXEL)
			return "Not a voxel volume";
		auto lock = plan.m_locks.find(edit.def);
		if(lock != plan.m_locks.end() && lock->second != sender)
			return m_peers[lock->second].name+" is moving that";
		if(m_peers[sender].op_budget < edit.sets.size() / 10.0)
			return "Too many voxels at once; slow down";
		const std::map<int32_t, int32_t> &voxels = plan.m_voxels[edit.def];
		size_t added = 0;
		for(auto &pair : edit.sets){
			if(!valid_voxel_key(pair.first))
				return "A voxel outside the volume";
			if(pair.second != 0){
				auto p = plan.m_ents.find(pair.second);
				if(p == plan.m_ents.end() || p->second.type != "palette")
					return "A voxel's material is not a palette entry";
				if(!voxels.count(pair.first))
					added++;
			}
		}
		if(voxels.size() + added > MAX_VOXELS)
			return "The volume is full";
		return grows_past_limit(plan, {}, added);
	}

	// Drag locks, previews and presence

	void on_lock(const network::Packet &packet)
	{
		Plan *plan = plan_of(packet.sender);
		LockRequest req;
		std::pair<int32_t, ss_> result;
		if(!plan || !unpack(packet.data, req) ||
				req.ids.size() > MAX_OPS_PER_BATCH)
			return;
		result.first = req.seq;
		if(!can_edit(packet.sender)){
			result.second = edit_refusal(packet.sender);
		} else {
			for(int32_t id : req.ids){
				auto it = plan->m_locks.find(id);
				if(it != plan->m_locks.end() && it->second != packet.sender){
					result.second = m_peers[it->second].name+
							" is moving that";
					break;
				}
			}
		}
		if(result.second.empty()){
			// One drag at a time: what this user held before is let go
			unlock_all(*plan, packet.sender);
			for(int32_t id : req.ids)
				plan->m_locks[id] = packet.sender;
		}
		send(packet.sender, "fp:lock_result", pack(result));
	}

	void on_unlock(const network::Packet &packet)
	{
		Plan *plan = plan_of(packet.sender);
		if(!plan)
			return;
		unlock_all(*plan, packet.sender);
		// And what it was showing the others goes
		relay_preview(packet.sender, {});
	}

	void relay_preview(network::PeerId sender, const sv_<Entity> &ents)
	{
		Preview p;
		p.peer = (int32_t)sender;
		p.ents = ents;
		ss_ data = pack(p);
		const ss_ plan = m_peers[sender].plan;
		for(auto &pair : m_peers)
			if(!pair.second.name.empty() && pair.second.plan == plan &&
					pair.first != sender)
				send(pair.first, "fp:preview", data);
	}

	// A drag as it goes: where the dragged things would be, for the others
	// to draw. Nothing in the document changes until the drag's batch.
	void on_preview(const network::Packet &packet)
	{
		sv_<Entity> ents;
		if(!can_edit(packet.sender) || !unpack(packet.data, ents) ||
				ents.size() > MAX_OPS_PER_BATCH)
			return;
		Plan *plan = plan_of(packet.sender);
		if(!plan || !spend_msg(packet.sender, 1))
			return;
		for(const Entity &e : ents){
			const ss_ err = plan->check_preview(e);
			if(!err.empty()){
				log_v(MODULE, "fp:preview from %zu dropped: %s",
						(size_t)packet.sender, cs(err));
				return;
			}
		}
		relay_preview(packet.sender, ents);
	}

	void on_presence(const network::Packet &packet)
	{
		Plan *plan = plan_of(packet.sender);
		if(!plan || m_peers[packet.sender].camera ||
				!spend_msg(packet.sender, 1))
			return;
		Peer &peer = m_peers[packet.sender];
		Presence p;
		if(!unpack(packet.data, p) || p.sel.size() > 1000)
			return;
		peer.presence = p;
		peer.has_presence = true;
		PresenceOut out;
		out.peer = (int32_t)packet.sender;
		out.name = peer.name;
		out.p = p;
		ss_ data = pack(out);
		for(auto &pair : m_peers)
			if(!pair.second.name.empty() && pair.second.plan == plan->m_name &&
					pair.first != packet.sender)
				send(pair.first, "fp:presence", data);
	}

	void send(network::PeerId peer, const ss_ &name, const ss_ &data)
	{
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, name, data);
		});
	}

	void send_to_plan(const ss_ &plan, const ss_ &name, const ss_ &data)
	{
		for(auto &pair : m_peers)
			if(!pair.second.name.empty() && pair.second.plan == plan)
				send(pair.first, name, data);
	}

	void send_chat(network::PeerId peer, const ss_ &text)
	{
		send(peer, "fp:chat", pack(text));
	}

	// Accounts ([VANILLA_PUBLIC] 2: builtin/accounts)

	// What the user may do: the server's admin, and in the plan they are in
	// edit and manage it ([FP_PLANS] 2)
	void send_privs(network::PeerId peer)
	{
		sv_<ss_> privs;
		const ss_ role = peer_role(peer);
		if(is_admin(m_peers[peer].name))
			privs.push_back("admin");
		Plan *plan = plan_of(peer);
		if(role_edits(role)){
			privs.push_back("can_edit");
			if(plan && editing(peer, plan->m_name))
				privs.push_back("edit");
		}
		if(role_manages(role))
			privs.push_back("manage");
		send(peer, "fp:privs", pack(privs));
	}

	// In: the plans come next ([FP_PLANS] 4), and the plan the launcher
	// named for its own user
	void on_accounts_login(const accounts::Login &login)
	{
		auto it = m_peers.find(login.peer);
		if(it == m_peers.end())
			return;
		it->second.name = login.name;
		// [FP_MCP] The server's camera: in, and nothing of a user's
		if(m_cam.joined(m_server, login.peer, login.name)){
			it->second.camera = true;
			m_cam.ready = true;
			log_i(MODULE, "The server's camera is in (peer %zu, %s, %.1f s "
					"after its start)", (size_t)login.peer, cs(m_cam.mode),
					(interface::os::time_us() - m_cam.started) / 1e6);
			return;
		}
		send(login.peer, "fp:launch", pack(is_local(login.peer) ?
				m_launch_plan : ss_()));
		send_privs(login.peer);
		send_plans(login.peer);
		send_groups(login.peer);
		send_group_backlog(login.peer);
	}

	// [FP_ABUSE] 4: an account deleted. Its plans go, with their
	// pictures and backups; its invites, made and had; and each group it
	// was the last admin of goes to another member -- the highest trust
	// level, then the one in it longest -- or, with none left, is deleted
	// An agent token's undo, by its id; "" every token's
	void drop_agent_undo(const ss_ &id)
	{
		for(auto it = m_agent_undo.begin(); it != m_agent_undo.end();)
			it = id.empty() || it->first.find("\n"+id+"\n") != ss_::npos ?
					m_agent_undo.erase(it) : std::next(it);
	}

	void on_agent_revoked(const accounts::Login &login)
	{
		drop_agent_undo(login.name);
	}

	void on_accounts_deleted(const accounts::Login &login)
	{
		const ss_ &gone = login.name;
		for(const ss_ &name : plan_names()){
			if(plan_meta(name).owner != gone)
				continue;
			for(auto &pair : m_peers)
				if(pair.second.plan == name)
					to_plans(pair.first, "The plan's owner's account was deleted");
			close_plan(name);
			storage::access(m_server, [&](storage::Interface *istorage){
				istorage->remove(name);
			});
			for(auto &pair : m_groups)
				pair.second.shares.erase(name);
			drop_stars(name);
			log_i(MODULE, "The plan %s of the deleted account %s deleted",
					cs(name), cs(gone));
		}
		m_groups_save->store("fav")->remove(gone);
		// Its roles in the others' plans: the name is free again, and a new
		// account of it got them ([SECURITY_RUN_3])
		for(const ss_ &name : plan_names()){
			auto open = m_plans.find(name);
			if(open != m_plans.end()){
				open->second->m_store->remove("role/"+gone);
				continue;
			}
			storage::access(m_server, [&](storage::Interface *istorage){
				storage::Save *save = istorage->open(name);
				if(!save)
					return;
				save->store("main")->remove("role/"+gone);
				istorage->close(save);
			});
			m_closed_meta.erase(name);
		}
		sv_<int32_t> ids;
		for(auto &pair : m_groups)
			ids.push_back(pair.first);
		for(int32_t id : ids){
			Group &g = m_groups[id];
			GroupMore &more = m_more[id];
			for(auto it = g.invites.begin(); it != g.invites.end();){
				if(it->first == gone || it->second == gone)
					it = g.invites.erase(it);
				else
					++it;
			}
			more.declined.erase(gone);
			more.blocked.erase(gone);
			const bool was_admin = g.members.count(gone) &&
					g.members[gone] == "admin";
			g.members.erase(gone);
			more.joined.erase(gone);
			if(g.members.empty()){
				log_i(MODULE, "The group %i (%s) deleted with its last "
						"member %s", id, cs(g.name), cs(gone));
				m_groups.erase(id);
				m_group_chat.erase(id);
				save_group(id);
				continue;
			}
			ss_ heir;
			bool has_admin = false;
			for(auto &m : g.members)
				has_admin |= m.second == "admin";
			if(was_admin && !has_admin){
				int best_lv = -1;
				int64_t best_joined = 0;
				for(auto &m : g.members){
					const int lv = level_of(m.first);
					const int64_t j = more.joined.count(m.first) ?
							more.joined[m.first] : 0;
					if(lv > best_lv || (lv == best_lv && j < best_joined)){
						heir = m.first;
						best_lv = lv;
						best_joined = j;
					}
				}
				g.members[heir] = "admin";
				log_i(MODULE, "The group %i (%s) of the deleted account %s "
						"goes to %s", id, cs(g.name), cs(gone), cs(heir));
			}
			if(more.creator == gone){
				for(auto &m : g.members)
					if(heir.empty() && m.second == "admin")
						heir = m.first;
				more.creator = heir;
			}
			save_group(id);
		}
		storage::Store *store = m_groups_save->store("main");
		store->remove("days/"+gone);
		store->remove("invday/"+gone);
		m_edit_day.erase(gone);
		m_usage.at = -USAGE_KEEP_S;
		usage_all();
		send_groups_all();
		send_plans_to_idle();
	}

	void on_accounts_privs(const accounts::Login &login)
	{
		if(m_peers.count(login.peer))
			send_privs(login.peer);
	}

	// Chat, in the plan the user is in

	void on_chat(const network::Packet &packet)
	{
		Plan *plan = plan_of(packet.sender);
		if(!plan || !spend_msg(packet.sender, 20))
			return;
		ss_ text;
		if(!unpack(packet.data, text) || text.empty() || text.size() > 500 ||
				!valid_text(text))
			return;
		// The chat commands are the pause menu's now ([FP_ACCESS] 4)
		if(text[0] == '/'){
			send_chat(packet.sender, "The commands are in the pause menu "
					"(Esc): Accounts..., Plan members..., My account...");
			return;
		}
		send_to_plan(plan->m_name, "fp:chat",
				pack("<"+m_peers[packet.sender].name+"> "+text));
	}

	// **A group's chat** ([FP_GROUP_CHAT]): to its members wherever they
	// are, in any plan or none; old = 1 for the kept lines a login gets
	struct GroupChat
	{
		int32_t group = 0;
		ss_ text;
		uint8_t old = 0;
		template<class Archive>
		void serialize(Archive &archive){
			archive(group, text, old);
		}
	};
	static const size_t GROUP_CHAT_KEEP = 50;

	void on_group_chat(const network::Packet &packet)
	{
		auto pit = m_peers.find(packet.sender);
		GroupChat c;
		if(pit == m_peers.end() || pit->second.name.empty() ||
				!spend_msg(packet.sender, 20) || !unpack(packet.data, c))
			return;
		if(c.text.empty() || c.text.size() > 500 || !valid_text(c.text))
			return;
		auto git = m_groups.find(c.group);
		const ss_ user = pit->second.name;
		if(git == m_groups.end() || !git->second.members.count(user))
			return send_chat(packet.sender, "You are not a member of that group");
		c.text = "<"+user+"> "+c.text;
		c.old = 0;
		std::deque<ss_> &kept = m_group_chat[c.group];
		kept.push_back(c.text);
		while(kept.size() > GROUP_CHAT_KEEP)
			kept.pop_front();
		const ss_ data = pack(c);
		for(auto &pair : m_peers)
			if(git->second.members.count(pair.second.name))
				send(pair.first, "fp:group_chat", data);
	}

	void send_group_backlog(network::PeerId peer)
	{
		const ss_ user = m_peers[peer].name;
		for(auto &pair : m_group_chat){
			auto git = m_groups.find(pair.first);
			if(git == m_groups.end() || !git->second.members.count(user))
				continue;
			for(const ss_ &line : pair.second){
				GroupChat c;
				c.group = pair.first;
				c.text = line;
				c.old = 1;
				send(peer, "fp:group_chat", pack(c));
			}
		}
	}

	struct AdminRequest
	{
		ss_ cmd;
		ss_ name;
		ss_ arg;
		uint8_t on = 0;
		template<class Archive>
		void serialize(Archive &archive){
			archive(cmd, name, arg, on);
		}
	};

	// Batches

	struct Batch
	{
		int32_t seq = 0;
		sv_<Op> ops;
		template<class Archive>
		void serialize(Archive &archive){
			archive(seq, ops);
		}
	};

	struct BatchResult
	{
		int32_t seq = 0;
		ss_ error;
		std::map<int32_t, int32_t> placeholders;
		template<class Archive>
		void serialize(Archive &archive){
			archive(seq, error, placeholders);
		}
	};

	// The plan's image materials' pictures to a peer in it, each as
	// "fp:image_data" {file, data}, or only `only`
	// simplified: each join is sent all of them (MAX_MAT_IMAGE_FILES at
	// most, within the owner's storage), used or not
	struct ImageData
	{
		ss_ file;
		ss_ data;
		template<class Archive>
		void serialize(Archive &archive){
			archive(file, data);
		}
	};
	void send_material_images(Plan &plan, network::PeerId peer,
			const ss_ &only = "")
	{
		for(const ss_ &name : plan.m_images){
			if((!material_image_name(name) && !model_file_name(name)) ||
					(!only.empty() && name != only))
				continue;
			const ss_ data = read_bytes(plan.m_save->path()+"/images/"+name);
			if(!data.empty())
				send(peer, "fp:image_data", pack(ImageData{name, data}));
		}
	}

	// **"fp:image"**: a picture's bytes for an image material, from an editor
	// of the plan (the editor's "Choose an image...", a paste's), checked by
	// image_refusal() as image_stripped() leaves it, stored as
	// images/<material_image_file()> against the owner's storage and sent to
	// everyone in the plan; one the plan has already is answered alone.
	// Answered with "fp:image_result" {error, file, w, h, avg}; the editor
	// then sets an entry's `image` to the file, an edit as any. Over a limit
	// (files, pixels, the owner's storage), the pictures no entry uses go
	// if that makes it fit, but those an editor's next edit may name (its
	// uploads since its last batch: Peer::pics_pending); if not, it is
	// refused with them kept.
	// simplified: an undo of an entry, or a backup restored, past an upload
	// that took its picture away has the entry drawn plain
	struct ImageResult
	{
		ss_ error;
		ss_ file;
		int32_t w = 0, h = 0, avg = 0;
		template<class Archive>
		void serialize(Archive &archive){
			archive(error, file, w, h, avg);
		}
	};
	void on_image(const network::Packet &packet)
	{
		Plan *plan = plan_of(packet.sender);
		const ss_ user = plan ? m_peers[packet.sender].name : ss_();
		ImageResult r;
		auto answer = [&](const ss_ &why){
			r.error = why;
			if(!why.empty())
				log_i(MODULE, "A picture from %s refused: %s", cs(user), cs(why));
			send(packet.sender, "fp:image_result", pack(r));
		};
		if(!plan)
			return answer("Not in a plan");
		// (as a chat line: five a second, ten at once, as a paste sends; a
		// viewer's refused ones too)
		if(!spend_msg(packet.sender, 20))
			return answer("Too many pictures; slow down");
		if(!can_edit(packet.sender))
			return answer(edit_refusal(packet.sender));
		// (what stripping takes away has a little room: a camera's EXIF, a
		// profile)
		if(packet.data.size() > MAX_MAT_IMAGE_BYTES + (1 << 20))
			return answer("The picture is over "+
					itos((int)(MAX_MAT_IMAGE_BYTES >> 20))+" MiB");
		const ss_ data = image_stripped(packet.data);
		const ss_ why = image_refusal(data, r.w, r.h, r.avg);
		if(!why.empty())
			return answer(why);
		namespace fs = interface::fs;
		r.file = material_image_file(data);
		m_peers[packet.sender].pics_pending.insert(r.file);
		if(std::find(plan->m_images.begin(), plan->m_images.end(), r.file) !=
				plan->m_images.end()){
			log_i(MODULE, "%s chose the picture %s, which %s has", cs(user),
					cs(r.file), cs(plan->m_name));
			return answer("");
		}
		const ss_ dir = plan->m_save->path()+"/images";
		set_<ss_> keep;
		for(auto &pair : plan->m_ents)
			if(pair.second.type == "palette")
				keep.insert(pair.second.strs["image"]);
		for(auto &pair : m_peers)
			if(pair.second.plan == plan->m_name)
				keep.insert(pair.second.pics_pending.begin(),
						pair.second.pics_pending.end());
		struct Pic { ss_ path; uint64_t pixels, size; bool kept; };
		sv_<Pic> pics;
		for(const ss_ &name : plan->m_images){
			if(!material_image_name(name))
				continue;
			const ss_ path = dir+"/"+name;
			// (the header's bytes; a JPEG's frame header past them, whole)
			uint32_t w = 0, h = 0;
			if(!image_header_size(read_bytes(path, 64 * 1024), w, h))
				image_header_size(read_bytes(path), w, h);
			pics.push_back({path, (uint64_t)w * h, fs::file_size(path),
					keep.count(name) > 0});
		}
		// The limits with the pictures there, and if over one, again
		// without the unused ones, which go only if that makes it fit (kept
		// till then: an undo of a change of picture draws the old one)
		ss_ owner, no;
		plan->m_store->get("meta/owner", owner);
		uint64_t freed = 0;
		int drop = 0;
		for(; drop < 2 && (drop == 0 || !no.empty()); drop++){
			uint64_t pixels = (uint64_t)r.w * r.h, unused = 0;
			size_t files = 0;
			for(const Pic &p : pics){
				if(drop && !p.kept){
					unused += p.size;
					continue;
				}
				pixels += p.pixels;
				files++;
			}
			usage_change(owner, -(int64_t)unused);
			const ss_ full = owner.empty() ? "" : over_limit(owner, data.size());
			usage_change(owner, unused);
			no = files >= MAX_MAT_IMAGE_FILES ?
					"The plan has "+itos((int)files)+" pictures in use" :
					pixels > MAX_MAT_IMAGE_PIXELS ? "The plan's pictures would be "+
					itos((int)(pixels >> 20))+" M pixels; "+
					itos((int)(MAX_MAT_IMAGE_PIXELS >> 20))+" M at most" :
					!full.empty() ? "Not stored in "+owner+"'s plan: "+full : "";
		}
		if(drop == 2 && no.empty()){
			for(const Pic &p : pics)
				if(!p.kept && fs::remove_all(p.path))
					freed += p.size;
			usage_change(owner, -(int64_t)freed);
		}
		// (whole or not at all)
		if(no.empty() && (!fs::create_directories(dir) ||
				!fs::write_file(dir+"/"+r.file, data)))
			no = "Could not store the picture";
		// (once: it hashes the pictures to trace over again)
		if(freed || no.empty())
			plan->find_images();
		if(!no.empty())
			return answer(no);
		usage_change(owner, data.size());
		log_i(MODULE, "%s stored the picture %s in %s (%i x %i, %zu bytes of "
				"%zu sent)", cs(user), cs(r.file), cs(plan->m_name), r.w, r.h,
				data.size(), packet.data.size());
		for(auto &pair : m_peers)
			if(!pair.second.name.empty() && pair.second.plan == plan->m_name)
				send_material_images(*plan, pair.first, r.file);
		answer("");
	}

	// **"fp:model"** ([FP_FURNITURE_GLB]): a GLB's bytes from an editor of
	// the plan ("Import model..."), at most glb::MAX_FILE, in pieces of at
	// most MODEL_PIECE ([FP_GLB_COMPAT]: a packet is at most 80 MiB, and a
	// model up to 200), each the total and the piece's offset (u32 LE)
	// and its bytes, in order; gathered by on_model(). Read by
	// glb::sanitize() in a child process (start_model_job()), which a tick
	// polls; its result checked again here (model_refusal()), stored as
	// images/<model_file()> against the owner's storage and sent to
	// everyone in the plan as a picture is ("fp:image_data"). Answered with
	// "fp:model_result" {error, file, tris, w, h, d} (the model's own size,
	// mm); the editor then sets a furniture definition's `model` to the
	// file, an edit as any. A model has at most glb::MAX_TRIS triangles and
	// a plan's models together MAX_PLAN_TRIS: a heavier one is shrunk.
	// simplified: a model no definition names any more stays in images/
	// (not exported, not counted); a cleanup of unused ones is the upgrade
	struct ModelResult
	{
		ss_ error;
		ss_ file;
		int32_t tris = 0, w = 0, h = 0, d = 0;
		template<class Archive>
		void serialize(Archive &archive){
			archive(error, file, tris, w, h, d);
		}
	};
	struct ModelJob
	{
		network::PeerId peer = 0;
		ss_ plan;
		int pid = -1, fd = -1;
		size_t mcp_key = 0;
		uint32_t max_tris = 0;
		ss_ out;
		float age = 0;
	};
	sv_<ModelJob> m_model_jobs;
	// [FP_GLB_COMPAT] The uploads being gathered, by peer: its plan, the
	// total and the bytes so far, the seconds since its last piece. At
	// most 2 at once (the jobs' count), one an account; one with no piece
	// for 30 s is dropped (age_model_parts())
	struct ModelParts
	{
		ss_ plan, account;
		size_t total = 0;
		ss_ data;
		float idle = 0;
	};
	std::map<network::PeerId, ModelParts> m_model_parts;
	static const size_t MODEL_PIECE = 16 * 1024 * 1024;

	void model_answer(network::PeerId peer, const ModelResult &r)
	{
		if(!r.error.empty())
			log_i(MODULE, "A model from %s refused: %s",
					cs(m_peers[peer].name), cs(r.error));
		send(peer, "fp:model_result", pack(r));
	}

	void on_model(const network::Packet &packet)
	{
		const network::PeerId peer = packet.sender;
		const ss_ &d = packet.data;
		uint32_t total = 0, offset = 0;
		if(d.size() >= 8){
			memcpy(&total, d.data(), 4);
			memcpy(&offset, d.data() + 4, 4);
		}
		auto it = m_model_parts.find(peer);
		// (the rest of an upload refused at an earlier piece: answered once)
		if(offset != 0 && it == m_model_parts.end())
			return;
		Plan *plan = plan_of(peer);
		ModelResult r;
		const size_t piece = d.size() < 8 ? 0 : d.size() - 8;
		if(!plan)
			r.error = "Not in a plan";
		else if(!can_edit(peer))
			r.error = edit_refusal(peer);
		else if(d.size() < 8 || total == 0 || piece > MODEL_PIECE ||
				total > glb::MAX_FILE || piece > total - offset ||
				(it == m_model_parts.end() ? offset != 0 :
				offset != it->second.data.size() || total != it->second.total ||
				plan->m_name != it->second.plan))
			r.error = "The model's pieces do not fit together";
		else if(offset == 0 && !spend_msg(peer, 100))
			r.error = "Too many models; slow down";
		else if(offset == 0 && m_model_parts.size() - (it != m_model_parts.end()) >= 2)
			r.error = "The server is reading other models; try again in a moment";
		else if(offset == 0)
			for(const auto &pair : m_model_parts)
				if(pair.first != peer && pair.second.account == m_peers[peer].name)
					r.error = "Still sending your last model";
		if(!r.error.empty()){
			if(it != m_model_parts.end())
				m_model_parts.erase(it);
			return model_answer(peer, r);
		}
		if(offset == 0){
			ModelParts &p = m_model_parts[peer];
			p = ModelParts();
			p.plan = plan->m_name;
			p.account = m_peers[peer].name;
			p.total = total;
			it = m_model_parts.find(peer);
		}
		it->second.data.append(d, 8, piece);
		it->second.idle = 0;
		if(it->second.data.size() < total)
			return;
		const ss_ data = std::move(it->second.data);
		m_model_parts.erase(it);
		r.error = begin_model(*plan, peer, 0, data);
		if(!r.error.empty())
			return model_answer(peer, r);
		log_i(MODULE, "%s sent a model of %zu bytes to %s; reading it",
				cs(m_peers[peer].name), data.size(), cs(plan->m_name));
	}

	// A model's job started for a peer or for an agent's call (mcp_key,
	// agents.h's import_model; its answer then by m_mcp_waits), within
	// what is left of the plan's triangles; "" or why not
	ss_ begin_model(Plan &plan, network::PeerId peer, size_t mcp_key,
			const ss_ &data)
	{
		for(const ModelJob &j : m_model_jobs)
			if(peer && j.peer == peer)
				return "Still reading your last model";
		if(m_model_jobs.size() >= 2)
			return "The server is reading other models; try again in a moment";
		// The plan's models' triangles: what is left of its budget
		const uint64_t used = plan.plan_model_tris();
		if(used + 1000 > MAX_PLAN_TRIS)
			return "The plan's models have "+itos((int)used)+" triangles; "+
					itos((int)MAX_PLAN_TRIS)+" at most";
		const uint32_t max_tris =
				(uint32_t)std::min<uint64_t>(glb::MAX_TRIS, MAX_PLAN_TRIS - used);
		const ss_ why = start_model_job(peer, plan.m_name, data, max_tris);
		if(why.empty()){
			m_model_jobs.back().mcp_key = mcp_key;
			m_model_jobs.back().max_tris = max_tris;
		}
		return why;
	}

	// The uploads with no piece for 30 s dropped (m_model_parts)
	void age_model_parts(float dtime)
	{
		for(auto it = m_model_parts.begin(); it != m_model_parts.end();){
			it->second.idle += dtime;
			if(it->second.idle < 30){
				++it;
				continue;
			}
			ModelResult r;
			r.error = "The model's upload stopped";
			const network::PeerId peer = it->first;
			it = m_model_parts.erase(it);
			if(m_peers.count(peer))
				model_answer(peer, r);
		}
	}

#ifdef __linux__
	// The child that reads a model: the server's binary started again as
	// "buildat_server --fp-glb-child <max_tris>" (src/server/fp_glb_child.cpp),
	// the GLB on its stdin (a memfd), its stdout the pipe, every other
	// descriptor closed, and between the fork and the exec only
	// async-signal-safe calls: 1.5 GiB of address space, 20 s of CPU, no
	// file to write, no process to start, no core, killed with the server.
	// The helper adds its seccomp filter and NOFILE 0, writes glb::Out and
	// exits. A crash, a limit or the filter ends it: the model is refused.
	// poll_model_jobs() reads it and kills it after 30 s.
	ss_ start_model_job(network::PeerId peer, const ss_ &plan, const ss_ &data,
			uint32_t max_tris)
	{
		if(data.size() > glb::MAX_FILE)
			return "The model is over "+itos((int)(glb::MAX_FILE >> 20))+" MiB";
		// (the running binary itself, even replaced on disk since)
		char exe[] = "/proc/self/exe";
		char arg[16];
		snprintf(arg, sizeof arg, "%u", (unsigned)max_tris);
		char *argv[] = {exe, (char*)"--fp-glb-child", arg, nullptr};
		const int in = (int)syscall(SYS_memfd_create, "fp-glb", 1u /* MFD_CLOEXEC */);
		if(in < 0)
			return "The model could not be read here";
		for(size_t at = 0; at < data.size();){
			const ssize_t n = write(in, data.data() + at, data.size() - at);
			if(n <= 0){
				close(in);
				return "The model could not be read here";
			}
			at += n;
		}
		lseek(in, 0, SEEK_SET);
		int fds[2];
		if(pipe2(fds, O_CLOEXEC) != 0){
			close(in);
			return "The model could not be read here";
		}
		const pid_t parent = getpid();
		const pid_t pid = fork();
		if(pid < 0){
			close(in);
			close(fds[0]);
			close(fds[1]);
			return "The model could not be read here";
		}
		if(pid == 0){
			prctl(PR_SET_PDEATHSIG, SIGKILL);
			if(getppid() != parent)
				_exit(1);
			if(dup2(in, 0) != 0 || dup2(fds[1], 1) != 1)
				_exit(1);
			if(syscall(436 /* close_range */, 2u, ~0u, 0u) != 0)
				for(int fd = 2; fd < 65536; fd++)
					close(fd);
			struct rlimit r = {(rlim_t)3 << 29, (rlim_t)3 << 29};
			setrlimit(RLIMIT_AS, &r);
			r = {20, 20};
			setrlimit(RLIMIT_CPU, &r);
			r = {0, 0};
			setrlimit(RLIMIT_FSIZE, &r);
			setrlimit(RLIMIT_NPROC, &r);
			setrlimit(RLIMIT_CORE, &r);
			execv(exe, argv);
			_exit(127);
		}
		close(in);
		close(fds[1]);
		fcntl(fds[0], F_SETFL, O_NONBLOCK);
		ModelJob j;
		j.peer = peer;
		j.plan = plan;
		j.pid = pid;
		j.fd = fds[0];
		m_model_jobs.push_back(j);
		return "";
	}

	void end_model_job(ModelJob &j)
	{
		if(j.pid > 0){
			kill(j.pid, SIGKILL);
			waitpid(j.pid, nullptr, 0);
		}
		if(j.fd >= 0)
			close(j.fd);
		j.pid = j.fd = -1;
	}

	void poll_model_jobs(float dtime)
	{
		for(size_t i = 0; i < m_model_jobs.size();){
			ModelJob &j = m_model_jobs[i];
			j.age += dtime;
			bool eof = false;
			char buf[65536];
			for(;;){
				const ssize_t n = read(j.fd, buf, sizeof buf);
				if(n > 0){
					j.out.append(buf, n);
					continue;
				}
				eof = n == 0 || (errno != EAGAIN && errno != EINTR);
				break;
			}
			ModelResult r;
			if(!eof && j.age < 30 && j.out.size() <= MAX_IMAGE_BYTES + 4096){
				i++;
				continue;
			}
			int status = 0;
			if(eof && waitpid(j.pid, &status, 0) == j.pid)
				j.pid = -1;
			glb::Out o;
			if(!eof)
				r.error = j.age >= 30 ? "Reading the model took too long" :
						"The model came out too big";
			else if(!WIFEXITED(status) || WEXITSTATUS(status) != 0 ||
					!unpack(j.out, o))
				r.error = "The model could not be read here (too heavy?)";
			else
				r.error = o.error;
			const network::PeerId peer = j.peer;
			const ss_ plan_name = j.plan;
			const size_t key = j.mcp_key;
			const uint32_t j_max = j.max_tris;
			end_model_job(j);
			m_model_jobs.erase(m_model_jobs.begin() + i);
			auto pit = m_plans.find(plan_name);
			if(pit == m_plans.end() && r.error.empty())
				r.error = "The plan is not open any more";
			else if(pit != m_plans.end() && r.error.empty())
				store_model(*pit->second, o.file, r, j_max);
			if(key){
				json::Value a = json::object();
				a.set("file", r.file);
				a.set("tris", (int64_t)r.tris);
				a.set("w", (int64_t)r.w);
				a.set("h", (int64_t)r.h);
				a.set("d", (int64_t)r.d);
				m_mcp_waits.answer(m_server, key, r.error.empty() ? a.stringify() :
						"Model refused: "+r.error, !r.error.empty());
			} else if(m_peers.count(peer)){
				model_answer(peer, r);
			}
		}
	}
#else
	// simplified: a model is read in a child process on Linux only
	ss_ start_model_job(network::PeerId, const ss_&, const ss_&, uint32_t)
	{
		return "Importing a model needs a Linux server";
	}
	void end_model_job(ModelJob&){}
	void poll_model_jobs(float){}
#endif

	// A model the child made, checked again and kept in the plan's images/
	// (as on_image() keeps a picture), then sent to everyone in the plan
	void store_model(Plan &plan, const ss_ &data, ModelResult &r,
			uint32_t max_tris)
	{
		size_t tris = 0;
		r.error = model_refusal(data, tris);
		if(r.error.empty() && tris > max_tris)
			r.error = "The model has "+itos((int)tris)+" triangles; "+
					itos((int)max_tris)+" at most here";
		if(!r.error.empty())
			return;
		glb::ModelFile m;
		glb::check(data, m);
		r.file = model_file(data);
		r.tris = tris;
		r.w = m.size[0];
		r.h = m.size[1];
		r.d = m.size[2];
		if(std::find(plan.m_images.begin(), plan.m_images.end(), r.file) !=
				plan.m_images.end())
			return;
		namespace fs = interface::fs;
		ss_ owner;
		plan.m_store->get("meta/owner", owner);
		const ss_ full = owner.empty() ? "" : over_limit(owner, data.size());
		const ss_ dir = plan.m_save->path()+"/images";
		if(!full.empty())
			r.error = "Not stored in "+owner+"'s plan: "+full;
		else if(!fs::create_directories(dir) || !fs::write_file(dir+"/"+r.file, data))
			r.error = "Could not store the model";
		if(!r.error.empty())
			return;
		usage_change(owner, data.size());
		plan.find_images();
		log_i(MODULE, "Stored the model %s in %s (%i triangles, %zu bytes)",
				cs(r.file), cs(plan.m_name), r.tris, data.size());
		for(auto &pair : m_peers)
			if(!pair.second.name.empty() && pair.second.plan == plan.m_name)
				send_material_images(plan, pair.first, r.file);
	}

	void on_batch(const network::Packet &packet)
	{
		Plan *plan = plan_of(packet.sender);
		if(!plan)
			return;
		Peer &peer = m_peers[packet.sender];
		peer.pics_pending.clear();
		Batch batch;
		BatchResult result;
		if(!unpack(packet.data, batch)){
			result.error = "Malformed batch";
		} else if(!can_edit(packet.sender)){
			result.error = edit_refusal(packet.sender);
		} else if(batch.ops.size() > MAX_OPS_PER_BATCH){
			result.error = "Too many operations in one batch";
		} else if(peer.op_budget < batch.ops.size()){
			result.error = "Too many operations; slow down";
		} else if(!(result.error = locked_by_other(*plan, batch.ops,
				packet.sender)).empty()){
		} else if(!(result.error = grows_past_limit(*plan, batch.ops,
				0)).empty()){
		} else {
			peer.op_budget -= batch.ops.size();
			set_<int32_t> changed, deleted;
			result.error = plan->apply(batch.ops, result.placeholders, changed,
					deleted);
			peer.op_budget -= plan->m_check_work / CHECK_WORK_AN_OP;
			if(result.error.empty()){
				const ss_ made = after_edit(*plan, batch.seq, packet.sender,
						peer.name, batch.ops, changed, deleted);
				log_i(MODULE, "An edit by %s: %zu ops%s", cs(peer.name),
						batch.ops.size(), cs(made));
			}
		}
		result.seq = batch.seq;
		if(!result.error.empty())
			log_i(MODULE, "Batch %i from %s refused: %s", batch.seq,
					cs(peer.name), cs(result.error));
		send(packet.sender, "fp:batch_result", pack(result));
	}

	// An applied edit to the plan's clients, the editor's trust days and
	// the ghost: ", made: <types>" of what it made, for the log (a check
	// reads it: util/fp_touch_mode_check.sh), "" if nothing
	ss_ after_edit(Plan &plan, int32_t seq, network::PeerId sender,
			const ss_ &who, const sv_<Op> &ops, const set_<int32_t> &changed,
			const set_<int32_t> &deleted)
	{
		broadcast_changes(plan, seq, sender, changed, deleted);
		note_edit(who);
		if(ghost_on(&plan) != plan.m_ghost_on)
			send_ghost(&plan);
		ss_ made;
		for(const Op &op : ops)
			if(op.op == 0 && made.size() < 200)
				made += (made.empty() ? "" : " ")+op.ent.type;
		return made.empty() ? "" : ", made: "+made;
	}

	ss_ locked_by_other(Plan &plan, const sv_<Op> &ops, network::PeerId sender)
	{
		for(const Op &op : ops){
			auto it = plan.m_locks.find(op.ent.id);
			if(it != plan.m_locks.end() && it->second != sender)
				return m_peers[it->second].name+" is moving that";
		}
		return "";
	}

	struct Changes
	{
		int32_t seq = -1;       // the sender's batch, for the sender
		int32_t sender = 0;
		sv_<Entity> ents;
		sv_<int32_t> deleted;
		template<class Archive>
		void serialize(Archive &archive){
			archive(seq, sender, ents, deleted);
		}
	};

	void broadcast_changes(Plan &plan, int32_t seq, network::PeerId sender,
			const set_<int32_t> &changed, const set_<int32_t> &deleted)
	{
		Changes c;
		c.seq = -1;
		c.sender = (int32_t)sender;
		for(int32_t id : changed)
			if(!deleted.count(id))
				c.ents.push_back(plan.m_ents[id]);
		c.deleted.assign(deleted.begin(), deleted.end());
		// The sender's copy carries its batch's number, which is how it
		// knows the changes are its own
		ss_ others = pack(c);
		c.seq = seq;
		ss_ own = pack(c);
		for(auto &pair : m_peers)
			if(!pair.second.name.empty() && pair.second.plan == plan.m_name)
				send(pair.first, "fp:changes", pair.first == sender ? own : others);
	}

#include "agents.h"
};

extern "C" {
	BUILDAT_EXPORT void* createModule_main(interface::Server *server){
		return (void*)(new Module(server));
	}
}
}
// vim: set noet ts=4 sw=4:
