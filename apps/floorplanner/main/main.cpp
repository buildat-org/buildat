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
// A plan as a file ([FP_EXPORT]): what an import may be, at most
static const size_t MAX_IMPORT_BYTES = 64 * 1024 * 1024;
static const size_t MAX_IMPORT_IMAGES = 64;
static const char *EXPORT_MAGIC = "buildat-floorplan";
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
// is an outline extruded ([FP_PROFILE]).
enum DefKind { DK_BOX, DK_VOXEL, DK_OPENING, DK_DOOR, DK_WINDOW, DK_SWITCH,
	DK_STAIRS, DK_PROFILE, DK_COUNT };
// A profile's outline: at most this many points
static const size_t MAX_PROFILE_POINTS = 200;

// [FP_ELECTRICAL] What a box is for. Every box is a junction too.
// electrical.lua's ROLE has the same numbers.
enum EBoxRole { EB_JUNCTION, EB_SWITCH, EB_OUTLET, EB_DEVICE, EB_CEILING,
	EB_EQUIPMENT, EB_BOARD, EB_THERMOSTAT, EB_CABINET, EB_COUNT };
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
	MK_GLASS, MK_METAL, MK_TILE, MK_FABRIC, MK_PLASTER, MK_PANEL, MK_COUNT };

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
		{"grid", 1, 1000, 100}, // mm, what the plan snaps to
		// Floor to floor, where "Add a floor above" puts one ([FP_LAYOUTS])
		{"floor_step", 1000, 20000, 3000},
		// The branch point drawn as a ghost in 2D ([FP_GHOST])
		{"ghost", 0, 1, 0},
		// [FP_ELECTRICAL] A new box's mounting height by its role, mm over
		// the floor; a junction box's below the ceiling; a conduit's
		// diameter where a run gives none
		// simplified: picks (switch and outlet as Finnish practice, the
		// rest guesses), each the user's to change in Plan settings
		{"el_h_switch", 0, 10000, 1050},
		{"el_h_outlet", 0, 10000, 300},
		{"el_h_device", 0, 10000, 1050},
		{"el_h_equipment", 0, 10000, 600},
		{"el_h_board", 0, 10000, 1500},
		{"el_h_junction", 0, 5000, 150},
		{"el_conduit_d", 5, 200, 20},
		// The listing's cable: a slack at each box end and a waste on the
		// whole length ([FP_ELECTRICAL] stage 2)
		// simplified: picks, the user's to change in Plan settings
		{"el_slack", 0, 5000, 300},
		{"el_waste", 0, 100, 10},
		// The Electrical view's look, the plan's so that a printout's is
		// part of it: a symbol unit in plan mm (0: 16 pixels on the
		// screen), the labels' text in mm, objects 0 normal 1 dim 2 faint
		// 3 hidden, walls 0-2 the same, outlines 1 grey 0 off, and the
		// labels drawn: bits 1 conductors, 2 cable, 4 circuit, 8 length,
		// 16 box height, 32 box name, 64 switch inserts, 128 the legend;
		// the warnings' markers 1 on, 0 off (for a printout); the circuits
		// shown: 0 all, -1 power, -2 data, n the circuit numbered n (a
		// printout a circuit)
		// simplified: picks: symbols 30 mm and text 40 mm (the user,
		// 2026-12-01: fits a busy design, still reasonably sized), the
		// dimming as before, the circuit numbers only
		{"el_sym", 0, 1000, 30},
		{"el_text", 10, 2000, 40},
		{"el_objects", 0, 3, 1},
		{"el_walls", 0, 2, 1},
		{"el_outline", 0, 1, 1},
		{"el_labels", 0, 255, 4},
		{"el_warn", 0, 1, 1},
		{"el_circuit", -2, 999, 0},
		// Existing parts (a renovation's): 0 drawn as the rest, 1 grey, 2
		// hidden (existing boxes and fully existing runs)
		{"el_exist", 0, 2, 1},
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
		// [FP_ELECTRICAL] Whether its floors and ceilings have a cavity
		// boxes and runs may go in; a room may say otherwise
		// simplified: picks, a ceiling with one and a floor (a slab)
		// without
		{"cavity_floor", 0, 1, 0},
		{"cavity_ceiling", 0, 1, 1},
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
	}, {}, {}},
	{"room", {
		{"mat_floor", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_ceiling", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"ceiling", 0, 10000, 0}, // 0: the plan's
		// [FP_ELECTRICAL] 0 the layout's cavity, 1 one, 2 none
		{"cavity_floor", 0, 2, 0},
		{"cavity_ceiling", 0, 2, 0},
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
		{"leaf", 0, 2, 0},       // door: single, double; window: fixed, casement, double casement
		{"glazed", 0, 1, 0},     // door: a glass pane in each leaf (user)
		{"measure", 0, 1, 0},    // window: w, h and sill read as the frame's, or the glass's (user)
		{"voxel_size", 1, 1000, 50}, // a voxel volume's, mm
		// Stairs: w wide, rising h over their depth d along +Z in this
		// many equal steps
		{"steps", 1, 200, 15},
		{"mat", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_leaf", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
		{"mat_glass", 0, INT32_MAX, 0, "palette", OnDelete::Restrict, true},
	}, {}, {
		// [FP_PROFILE] A profile's outline: x, y pairs in mm in its own
		// frame (x across, y up, its instance's origin at 0, 0), closed,
		// extruded d along its z about 0; w and h follow its extent
		{"pts", nullptr, OnDelete::None, 0},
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
		{"offset", 0, 20000, 0},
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
	// ceiling box's `lamps`: the lamp objects at it, which walking's use key
	// on a switch controlling it turns ([FP_LIGHTS_ELEC]), circuits or not.
	// unchecked 1 ([FP_EL_UNCHECKED]): out of its own rules (a flush box's
	// cavity) and its circuits' rules about their boxes, warning of nothing.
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
		{"outlet", 0, 1, 0},       // 0 Schuko, 1 RJ45
		{"count", 1, 8, 1},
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
	}, {
		{"name", ""},              // a board's, an equipment box's label
	}, []{
		sv_<ListField> l;
		for(const ss_ &n : EB_CONTROLS)
			l.push_back({n.c_str(), "ebox", OnDelete::Remove, 0});
		l.push_back({"mode", nullptr, OnDelete::None, 0});
		l.push_back({"order", nullptr, OnDelete::None, 0});
		l.push_back({"lamps", "instance", OnDelete::Remove, 0});
		return l;
	}()},
	// A final circuit: its board and number there, power (0) or data, its
	// conductors (bits PE 1, N 2, L1 4, L2 8, L3 16, and `wires`, custom
	// names between commas), its fuse in A, its cross section (1 1.5 mm2,
	// 2 2.5, 3 6.0, 4 CAT5E) and whether its runs are in conduit
	{"circuit", {
		{"board", 1, INT32_MAX, 0, "ebox", OnDelete::Cascade},
		{"number", 1, 999, 1},
		{"kind", 0, 1, 0},
		{"cond", 0, 31, 7},
		{"fuse", 1, 1000, 10},
		{"section", 1, 4, 1},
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
	// conduit_d mm (0 the settings'); cable 0 by its conductors, 1 ML, 2
	// MMJ, 3 MCMK, 4 CAT5E; section 0 the circuit's, else as its; elev the
	// height over the floor a wall route runs at, 0 the higher box's. b in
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
		{"cable", 0, 4, 0},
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
	}, {
		{"name", "material"},
		// [FP_SAMPLE_FIT]'s samples: "rrggbb name" each, ';' between
		{"samples", ""},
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

// A picture's file name in a plan's images/: a PNG or JPEG by its
// extension, one name and no path, not hidden
static bool valid_image_name(const ss_ &name)
{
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
	ss_ lower = name;
	for(char &c : lower)
		c = tolower(c);
	if(interface::fs::check_file_extension(lower.c_str(), "png"))
		return data.compare(0, 8, "\x89PNG\r\n\x1a\n") == 0;
	return data.size() >= 3 && (unsigned char)data[0] == 0xff &&
			(unsigned char)data[1] == 0xd8 && (unsigned char)data[2] == 0xff;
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


// One open plan ([FP_PLANS] 3): its save, and all of it in memory. The
// server has open as many as are in use, and closes one PLAN_IDLE_S after
// the last user has left it.
struct Plan
{
	interface::Server *m_server;
	ss_ m_name;
	// Owned by builtin/storage, which closes it when it unloads
	storage::Save *m_save = nullptr;
	storage::Store *m_store = nullptr;

	std::map<int32_t, Entity> m_ents;
	// What apply()'s rule checks looked at, an entity, a room's corner, a
	// group's member or a profile's pair of edges a unit: an edit past
	// MAX_CHECK_WORK is refused, and an editor pays for it
	// (CHECK_WORK_AN_OP), as a batch of big rooms and long runs on the
	// floor costs seconds of the module's thread
	static constexpr uint64_t MAX_CHECK_WORK = 50000000;
	uint64_t m_check_work = 0;
	// The rooms' outlines, made once an apply() by cavity_at()
	struct RoomShape
	{
		const Entity *room;
		int32_t layout;
		double area, x0, z0, x1, z1;
		sv_<std::pair<double, double>> pts;
	};
	sv_<RoomShape> m_shapes;
	bool m_shapes_made = false;
	// Each circuit's runs and its check's answer, made once an apply() by
	// check_circuit(): a batch of runs on one circuit checks it once
	std::map<int32_t, sv_<const Entity*>> m_circuit_runs;
	std::map<int32_t, ss_> m_circuits_checked;
	bool m_circuit_runs_made = false;
	// Each grouped instance's objgroup, -1 for one in two, made once an
	// apply() by group_of()
	std::map<int32_t, int32_t> m_groups;
	bool m_groups_made = false;
	// What the above hold, gone: they point into m_ents
	void forget_checks()
	{
		m_shapes.clear();
		m_shapes_made = false;
		m_groups.clear();
		m_groups_made = false;
		m_circuit_runs.clear();
		m_circuits_checked.clear();
		m_circuit_runs_made = false;
	}
	// Each voxel volume's voxels: the cell, packed as voxel_key() does, to
	// the palette entry it is made of. Kept when its definition is deleted,
	// so an undo that restores the definition gets them back.
	// simplified: a volume is one blob in the save and whole in memory; the
	// upgrade for big volumes is chunks, as voxelworld keeps them
	std::map<int32_t, std::map<int32_t, int32_t>> m_voxels;
	set_<int32_t> m_voxels_dirty;
	int32_t m_next_id = 1;
	set_<int32_t> m_dirty;
	// What is being dragged, and by whom: nobody else's batch may touch it
	std::map<int32_t, network::PeerId> m_locks;
	// The save's images/ as files for the clients: the pictures a plan can
	// be traced over. Put there by hand; a name is one file name.
	sv_<ss_> m_images;
	uint64_t m_images_bytes = 0;
	// Seconds with nobody in it
	float m_idle = 0;
	// Written to since the last backup, and when that was
	bool m_changed = false;
	int64_t m_last_backup = 0;
	// [FP_PLAN_LIST] What flush() writes is an edit, timed in meta/edited:
	// off for load()'s own fixes (a new plan's singletons, a migration)
	bool m_edits = false;
	// A backup opened to look at ([FP_BACKUPS]): the plan it is of, and
	// when it was made. Everyone in it is a viewer, and it goes when it
	// closes.
	ss_ m_backup_of;
	int64_t m_backup_id = 0;
	// The branch point's entities ([FP_GHOST]), read when first sent, and
	// whether its ghost was last sent on
	sv_<Entity> m_ghost;
	bool m_ghost_read = false;
	bool m_ghost_on = false;

	Plan(interface::Server *server, const ss_ &name):
		m_server(server), m_name(name)
	{}

	// The times of <save>/backups/*, newest first, and after them the
	// numbered ones from before ([FP_BACKUPS]) as -1, -2 and on: their
	// times are not known (each was copied again at every open, so their
	// files' times are all the last open's), and they are never thinned
	static sv_<int64_t> list_backups(const ss_ &path)
	{
		namespace fs = interface::fs;
		sv_<int64_t> ids, old;
		for(const fs::Node &n : fs::list_directory(path+"/backups")){
			if(!n.is_directory || n.name.empty() || n.name.size() > 18 ||
					n.name.find_first_not_of("0123456789") != ss_::npos)
				continue;
			const int64_t id = std::stoll(n.name);
			if(n.name.size() <= 2)
				old.push_back(-id);
			else
				ids.push_back(id);
		}
		std::sort(ids.begin(), ids.end(), std::greater<int64_t>());
		std::sort(old.begin(), old.end(), std::greater<int64_t>());
		ids.insert(ids.end(), old.begin(), old.end());
		return ids;
	}

	static ss_ backup_dir(const ss_ &path, int64_t id)
	{
		return path+"/backups/"+itos(id < 0 ? -id : id);
	}

	// A copy of the save into <save>/backups/<now>, then the old ones
	// thinned. The save is closed, or open and just flushed with nothing
	// written until this returns, so its write-ahead log is copied as it is.
	void backup(const ss_ &path)
	{
		namespace fs = interface::fs;
		const int64_t now = (int64_t)time(nullptr);
		const ss_ dir = path+"/backups";
		sv_<int64_t> ids;
		for(int64_t id : list_backups(path))
			if(id > 0)
				ids.push_back(id);
		if(ids.empty() || ids[0] < now){
			const ss_ to = dir+"/"+itos(now);
			fs::create_directories(to);
			bool ok = fs::copy_file(path+"/save.sqlite", to+"/save.sqlite");
			if(fs::path_exists(path+"/save.sqlite-wal"))
				ok = fs::copy_file(path+"/save.sqlite-wal",
						to+"/save.sqlite-wal") && ok;
			if(!ok){
				log_w(MODULE, "Could not back the plan up into %s", cs(to));
				fs::remove_all(to);
				return;
			}
			ids.push_back(now);
		}
		for(int64_t id : backups_to_drop(ids, now))
			fs::remove_all(dir+"/"+itos(id));
		m_last_backup = now;
		m_changed = false;
	}

	void find_images()
	{
		namespace fs = interface::fs;
		m_images.clear();
		m_images_bytes = 0;
		ss_ dir = m_save->path()+"/images";
		fs::create_directories(dir);
		for(const fs::Node &n : fs::list_directory(dir)){
			if(n.is_directory || !valid_image_name(n.name))
				continue;
			if(fs::file_size(dir+"/"+n.name) > MAX_IMAGE_BYTES){
				log_w(MODULE, "Image %s is too big to send; skipped",
						cs(n.name));
				continue;
			}
			m_images.push_back(n.name);
			m_images_bytes += fs::file_size(dir+"/"+n.name);
			client_file::access(m_server, [&](client_file::Interface *i){
				i->add_file_path("main/images/"+m_name+"/"+n.name, dir+"/"+n.name);
			});
		}
		log_i(MODULE, "%zu images to trace over", m_images.size());
	}

	bool load()
	{
		m_ents.clear();
		ss_ version;
		if(m_store->get("schema_version", version) &&
				std::stoi(version) > SCHEMA_VERSION){
			// A newer build's plan: refused rather than dropping what it has
			log_e(MODULE, "The plan %s is from a newer version (schema %s)",
					cs(m_name), cs(version));
			return false;
		}
		int32_t stored = version.empty() ? SCHEMA_VERSION : std::stoi(version);
		std::map<int32_t, sv_<int32_t>> old_lamps; // migrate_switches()'
		for(const ss_ &key : m_store->list("e/")){
			ss_ data;
			Entity e;
			if(!m_store->get(key, data) || !unpack(data, e) ||
					!find_schema(e.type)){
				log_w(MODULE, "Unreadable entity %s; skipped", cs(key));
				continue;
			}
			// 1 -> 2: a palette entry's colour became its own colour, and
			// `color` the paint over it
			if(stored < 2 && e.type == "palette" && e.ints.count("color") &&
					!e.ints.count("base")){
				e.ints["base"] = e.ints["color"];
				e.ints["color"] = 0xffffff;
			}
			if(old_el_look(e))
				m_dirty.insert(e.id);
			auto lamps = e.lists.find("lamps");
			if(e.type == "instance" && lamps != e.lists.end() &&
					!lamps->second.empty())
				old_lamps[e.id] = lamps->second;
			// A field added since it was saved takes its default, and one
			// that is gone goes
			Entity d = make_default(*find_schema(e.type));
			for(auto &pair : d.ints)
				if(e.ints.count(pair.first))
					pair.second = e.ints[pair.first];
			for(auto &pair : d.strs)
				if(e.strs.count(pair.first))
					pair.second = e.strs[pair.first];
			for(auto &pair : d.lists)
				if(e.lists.count(pair.first))
					pair.second = e.lists[pair.first];
			d.id = e.id;
			e = d;
			m_ents[e.id] = e;
			if(stored < SCHEMA_VERSION)
				m_dirty.insert(e.id);
			if(e.id >= m_next_id)
				m_next_id = e.id + 1;
		}
		// The singletons, and a first palette entry so a first wall has a
		// material
		for(const TypeSchema &s : SCHEMA){
			if(!s.singleton || find_singleton(s.type))
				continue;
			Entity e = make_default(s);
			e.id = m_next_id++;
			m_ents[e.id] = e;
			m_dirty.insert(e.id);
		}
		// 2 -> 3: a plan from before layouts is one, and so is a new one
		int32_t first_layout = 0;
		for(auto &pair : m_ents)
			if(pair.second.type == "layout"){
				first_layout = pair.first;
				break;
			}
		if(first_layout == 0){
			Entity e = make_default(*find_schema("layout"));
			e.id = first_layout = m_next_id++;
			m_ents[e.id] = e;
			m_dirty.insert(e.id);
		}
		set_<int32_t> moved;
		for(auto &pair : m_ents){
			Entity &e = pair.second;
			auto it = e.ints.find("layout");
			if(it == e.ints.end())
				continue;
			auto l = m_ents.find(it->second);
			if(l == m_ents.end() || l->second.type != "layout"){
				it->second = first_layout;
				m_dirty.insert(e.id);
				moved.insert(e.id);
			}
		}
		// A group's objects not in a wall and on one layout, the one most of
		// them are on (a tie: that of the first the above did not move); the
		// rest, moved by the above or before the rules covered an object's
		// moves, leave. A group of under two objects goes.
		for(auto it = m_ents.begin(); it != m_ents.end();){
			Entity &g = it->second;
			if(g.type != "objgroup"){
				++it;
				continue;
			}
			sv_<Entity*> objs;
			for(int32_t id : g.lists["members"]){
				auto i = m_ents.find(id);
				if(i != m_ents.end() && i->second.type == "instance")
					objs.push_back(&i->second);
			}
			// The layout most of those not in a wall share; of a tie, the
			// first one's the above did not move
			std::map<int32_t, size_t> on;
			for(Entity *i : objs)
				if(i->ints["host"] == 0)
					on[i->ints["layout"]]++;
			int32_t layout = 0;
			size_t most = 0;
			bool kept_put = false;
			for(Entity *i : objs){
				const int32_t l = i->ints["layout"];
				const bool put = !moved.count(i->id);
				if(i->ints["host"] == 0 && (on[l] > most ||
						(on[l] == most && put && !kept_put))){
					layout = l;
					most = on[l];
					kept_put = put;
				}
			}
			sv_<int32_t> &mem = g.lists["members"], kept;
			for(Entity *i : objs)
				if(i->ints["host"] == 0 && i->ints["layout"] == layout)
					kept.push_back(i->id);
			if(kept.size() == mem.size() && kept.size() >= 2){
				++it;
				continue;
			}
			log_i(MODULE, "%s: group %i: %zu of its %zu objects kept",
					cs(m_name), g.id, kept.size(), mem.size());
			m_dirty.insert(g.id);
			mem = kept;
			if(kept.size() < 2)
				it = m_ents.erase(it);
			else
				++it;
		}
		set_<int32_t> migrated = migrate_switches(m_ents, old_lamps, m_next_id);
		if(!migrated.empty())
			log_i(MODULE, "%s: the old switches made electrical boxes (%zu "
					"entities)", cs(m_name), migrated.size());
		m_dirty.insert(migrated.begin(), migrated.end());
		if(m_ents.size() == count_type("settings") + count_type("layout")){
			Entity e = make_default(*find_schema("palette"));
			e.id = m_next_id++;
			e.strs["name"] = "white drywall";
			m_ents[e.id] = e;
			m_dirty.insert(e.id);
		}
		m_voxels.clear();
		for(const ss_ &key : m_store->list("v/")){
			ss_ data;
			std::map<int32_t, int32_t> voxels;
			if(m_store->get(key, data) && unpack(data, voxels))
				m_voxels[std::stoi(key.substr(2))] = voxels;
		}
		m_store->set("schema_version", itos(SCHEMA_VERSION));
		log_i(MODULE, "Loaded %s: %zu entities and %zu voxel volumes",
				cs(m_name), m_ents.size(), m_voxels.size());
		return true;
	}

	size_t count_type(const ss_ &type)
	{
		size_t n = 0;
		for(auto &pair : m_ents)
			if(pair.second.type == type)
				n++;
		return n;
	}

	Entity* find_singleton(const ss_ &type)
	{
		for(auto &pair : m_ents)
			if(pair.second.type == type)
				return &pair.second;
		return nullptr;
	}

	// What the plan takes against its owner's USER_BYTES: its entities
	// and voxels as stored, and its pictures
	// simplified: the stored size by its parts, not the database file's,
	// which does not shrink when things are deleted; backups uncounted
	static uint64_t ent_bytes(const Entity &e)
	{
		uint64_t n = 16 + e.type.size();
		for(auto &i : e.ints)
			n += i.first.size() + 4;
		for(auto &t : e.strs)
			n += t.first.size() + t.second.size();
		for(auto &l : e.lists)
			n += l.first.size() + 4 * l.second.size();
		return n;
	}
	uint64_t bytes()
	{
		uint64_t n = m_images_bytes;
		for(auto &pair : m_ents)
			n += ent_bytes(pair.second);
		for(auto &pair : m_voxels)
			n += 8 * pair.second.size();
		return n;
	}

	void flush()
	{
		if(!m_store || (m_dirty.empty() && m_voxels_dirty.empty()))
			return;
		m_changed = true;
		m_store->batch([&](){
			// For the next open: changed since its last backup
			m_store->set("meta/unbacked", "1");
			if(m_edits)
				m_store->set("meta/edited", itos((int64_t)time(nullptr)));
			for(int32_t id : m_dirty){
				ss_ key = "e/"+itos(id);
				auto it = m_ents.find(id);
				if(it == m_ents.end())
					m_store->remove(key);
				else
					m_store->set(key, pack(it->second));
			}
			for(int32_t def : m_voxels_dirty)
				m_store->set("v/"+itos(def), pack(m_voxels[def]));
		});
		m_dirty.clear();
		m_voxels_dirty.clear();
	}


	// Every entity an apply() touched: whether it was there, and as it was
	typedef std::map<int32_t, std::pair<bool, Entity>> Journal;

	// Applies ops to the document, all or nothing. On success returns ""
	// and fills changed and deleted, and journal_out if given; on failure
	// the document is as it was. only (an agent's undo): the entities it
	// may change or delete; one more refuses it.
	ss_ apply(const sv_<Op> &ops, std::map<int32_t, int32_t> &placeholders,
			set_<int32_t> &changed, set_<int32_t> &deleted,
			Journal *journal_out = nullptr, const set_<int32_t> *only = nullptr)
	{
		m_check_work = 0;
		forget_checks();
		// The previous state of every entity touched, for rolling back
		Journal journal;
		int32_t next_id_before = m_next_id;
		auto touch = [&](int32_t id){
			if(journal.count(id))
				return;
			auto it = m_ents.find(id);
			journal[id] = it == m_ents.end() ? std::make_pair(false, Entity())
					: std::make_pair(true, it->second);
		};
		auto rollback = [&](const ss_ &error){
			for(auto &pair : journal){
				if(pair.second.first)
					m_ents[pair.first] = pair.second.second;
				else
					m_ents.erase(pair.first);
			}
			m_next_id = next_id_before;
			forget_checks();
			placeholders.clear();
			changed.clear();
			deleted.clear();
			return error;
		};
		auto resolve = [&](int32_t id) -> int32_t {
			if(id >= 0)
				return id;
			auto it = placeholders.find(id);
			return it == placeholders.end() ? -1 : it->second;
		};

		for(const Op &op : ops){
			const Entity &in = op.ent;
			if(op.op == 0){
				const TypeSchema *s = find_schema(in.type);
				if(!s || s->singleton)
					return rollback("Cannot create a \""+in.type+"\"");
				if(in.id >= 0 || placeholders.count(in.id))
					return rollback("A new entity needs a fresh negative id");
				if(m_ents.size() >= MAX_ENTITIES)
					return rollback("The plan is full");
				Entity e = make_default(*s);
				e.id = m_next_id++;
				placeholders[in.id] = e.id;
				touch(e.id);
				m_ents[e.id] = e;
				ss_ err = set_fields(e.id, in, resolve);
				if(!err.empty())
					return rollback(err);
				changed.insert(e.id);
			} else if(op.op == 1){
				int32_t id = resolve(in.id);
				if(!m_ents.count(id))
					return rollback("No entity "+itos(in.id));
				touch(id);
				ss_ err = set_fields(id, in, resolve);
				if(!err.empty())
					return rollback(err);
				changed.insert(id);
			} else if(op.op == 3){
				const TypeSchema *s = find_schema(in.type);
				if(!s || s->singleton)
					return rollback("Cannot restore a \""+in.type+"\"");
				if(in.id <= 0 || in.id >= m_next_id || m_ents.count(in.id))
					return rollback("Entity "+itos(in.id)+
							" cannot be restored");
				if(m_ents.size() >= MAX_ENTITIES)
					return rollback("The plan is full");
				Entity e = make_default(*s);
				e.id = in.id;
				touch(e.id);
				m_ents[e.id] = e;
				ss_ err = set_fields(e.id, in, resolve);
				if(!err.empty())
					return rollback(err);
				changed.insert(e.id);
				deleted.erase(e.id);
			} else if(op.op == 2){
				int32_t id = resolve(in.id);
				auto it = m_ents.find(id);
				if(it == m_ents.end())
					return rollback("No entity "+itos(in.id));
				if(find_schema(it->second.type)->singleton)
					return rollback("Cannot delete the "+it->second.type);
				touch(id);
				m_ents.erase(it);
				deleted.insert(id);
			} else {
				return rollback("Unknown operation");
			}
		}

		// What the deletes do to what referred to them, to a fixpoint: a
		// cascade can delete what something else refers to
		set_<int32_t> processed;
		for(;;){
			set_<int32_t> pending;
			for(int32_t id : deleted)
				if(!processed.count(id))
					pending.insert(id);
			if(pending.empty())
				break;
			processed.insert(pending.begin(), pending.end());
			sv_<int32_t> cascade;
			for(auto &pair : m_ents){
				Entity &e = pair.second;
				const TypeSchema *s = find_schema(e.type);
				for(const IntField &f : s->ints){
					if(!f.ref || !pending.count(e.ints[f.name]))
						continue;
					if(f.on_delete == OnDelete::Restrict)
						return rollback("A "+ss_(f.ref)+" still in use by "
								"a "+e.type+" cannot be deleted");
					cascade.push_back(e.id);
				}
				for(const ListField &f : s->lists){
					if(!f.ref)
						continue;
					sv_<int32_t> &list = e.lists[f.name];
					sv_<int32_t> kept;
					for(int32_t v : list)
						if(!pending.count(v))
							kept.push_back(v);
					if(kept.size() == list.size())
						continue;
					if(f.on_delete == OnDelete::Restrict)
						return rollback("A "+ss_(f.ref)+" still in use by "
								"a "+e.type+" cannot be deleted");
					touch(e.id);
					list = kept;
					changed.insert(e.id);
					if(list.size() < f.min_len)
						cascade.push_back(e.id);
				}
			}
			for(int32_t id : cascade){
				touch(id);
				m_ents.erase(id);
				deleted.insert(id);
			}
		}

		// A palette entry voxels are made of is in use, as much as one a
		// wall is made of
		for(int32_t id : deleted){
			auto it = journal.find(id);
			if(it == journal.end() || !it->second.first ||
					it->second.second.type != "palette")
				continue;
			for(auto &vol : m_voxels){
				if(!m_ents.count(vol.first))
					continue;
				for(auto &v : vol.second)
					if(v.second == id)
						return rollback("A palette entry still in use by "
								"voxels cannot be deleted");
			}
		}

		// Every reference of what changed points at what it may, all of them
		// before any rule: a rule looks at other entities (a box at its
		// runs, their other ends), which may be in this batch, unchecked
		for(int32_t id : changed){
			if(deleted.count(id))
				continue;
			ss_ err = check_refs(m_ents[id]);
			if(!err.empty())
				return rollback(err);
		}
		const ss_ too_much = "Too much to check in one edit: fewer runs, "
				"profiles or grouped objects, or fewer rooms or points on their "
				"routes";
		// An instance's group is checked with it: one moved to another
		// layout or into a wall is refused
		set_<int32_t> to_check;
		for(int32_t id : changed){
			if(deleted.count(id))
				continue;
			to_check.insert(id);
			if(m_ents[id].type == "instance" && group_of(id) > 0)
				to_check.insert(group_of(id));
		}
		if(m_check_work > MAX_CHECK_WORK)
			return rollback(too_much);
		for(int32_t id : to_check){
			ss_ err = check_rules(m_ents[id]);
			if(m_check_work > MAX_CHECK_WORK)
				return rollback(too_much);
			if(!err.empty())
				return rollback(err);
		}
		// A box's role, outlet kind or unchecked changed: its runs' circuits
		// (a data circuit's junction box made an outlet); other edits leave
		// them be
		for(int32_t id : to_check){
			// (to_check holds objgroups the journal has not: find, not [])
			const Entity &e = m_ents[id];
			auto old = journal.find(id);
			if(e.type != "ebox" || old == journal.end() || !old->second.first ||
					(old->second.second.ints.at("role") == e.ints.at("role") &&
					old->second.second.ints.at("outlet") == e.ints.at("outlet") &&
					old->second.second.ints.at("unchecked") == e.ints.at("unchecked")))
				continue;
			m_check_work += m_ents.size();
			for(auto &pair : m_ents){
				const Entity &r = pair.second;
				ss_ err = r.type == "erun" && (r.ints.at("a") == id ||
						r.ints.at("b") == id) ? check_circuit(r.ints.at("circuit")) : "";
				if(m_check_work > MAX_CHECK_WORK)
					return rollback(too_much);
				if(!err.empty())
					return rollback(err);
			}
		}
		forget_checks();
		if(only)
			for(const set_<int32_t> *s : {&changed, &deleted})
				for(int32_t id : *s)
					if(!only->count(id))
						return rollback("it would change entity "+itos(id)+
								", not of that edit's (someone's since, on what it "
								"made)");

		for(auto &pair : journal)
			m_dirty.insert(pair.first);
		if(journal_out)
			journal_out->swap(journal);
		return "";
	}

	// Sets the fields in `in` on entity id, with placeholders resolved and
	// every value checked against the schema. References are checked
	// after the whole batch, since they can point at what comes later.
	ss_ set_fields(int32_t id, const Entity &in,
			const std::function<int32_t(int32_t)> &resolve)
	{
		Entity &e = m_ents[id];
		const TypeSchema *s = find_schema(e.type);
		if(!in.type.empty() && in.type != e.type)
			return "Entity "+itos(id)+" is a "+e.type+", not a "+in.type;
		for(auto &pair : in.ints){
			const IntField *f = nullptr;
			for(const IntField &ff : s->ints)
				if(pair.first == ff.name)
					f = &ff;
			if(!f)
				return "A "+e.type+" has no field "+pair.first;
			int32_t v = pair.second;
			if(f->ref){
				v = resolve(v);
				if(v == 0 && f->optional){
					e.ints[f->name] = 0;
					continue;
				}
			}
			if(v < f->min || v > f->max)
				return e.type+"."+pair.first+" out of range";
			e.ints[f->name] = v;
		}
		for(auto &pair : in.strs){
			const StrField *f = nullptr;
			for(const StrField &ff : s->strs)
				if(pair.first == ff.name)
					f = &ff;
			if(!f)
				return "A "+e.type+" has no field "+pair.first;
			// simplified: the samples are one text, 4000 bytes or a
			// hundred-odd samples; a list of their own is the upgrade
			if(pair.second.size() > (ss_(f->name) == "samples" ?
					4000 : MAX_STRING) ||
					!valid_text(pair.second))
				return e.type+"."+pair.first+" is not a valid text";
			e.strs[f->name] = pair.second;
		}
		for(auto &pair : in.lists){
			const ListField *f = nullptr;
			for(const ListField &ff : s->lists)
				if(pair.first == ff.name)
					f = &ff;
			if(!f)
				return "A "+e.type+" has no field "+pair.first;
			if(pair.second.size() > MAX_LIST ||
					pair.second.size() < f->min_len)
				return e.type+"."+pair.first+" has a wrong length";
			sv_<int32_t> list;
			for(int32_t v : pair.second)
				list.push_back(f->ref ? resolve(v) : v);
			e.lists[f->name] = list;
		}
		return "";
	}

	// A drag as another user's client will draw it ([SECURITY_RUN_1]):
	// what the client previews is an entity already here and its plain
	// coordinates -- x, z, along -- so that is all a preview may be, in
	// the schema's range. It went to every peer in the plan unchecked, and
	// their editors merge it over the real entity.
	ss_ check_preview(const Entity &in)
	{
		auto it = m_ents.find(in.id);
		if(it == m_ents.end())
			return "No entity "+itos(in.id);
		const Entity &e = it->second;
		if(!in.type.empty() && in.type != e.type)
			return "Entity "+itos(in.id)+" is a "+e.type;
		if(!in.strs.empty() || !in.lists.empty())
			return "A preview moves things and changes nothing else";
		const TypeSchema *s = find_schema(e.type);
		for(auto &pair : in.ints){
			const IntField *f = nullptr;
			for(const IntField &ff : s->ints)
				if(pair.first == ff.name)
					f = &ff;
			if(!f || f->ref)
				return "A "+e.type+" previews no field "+pair.first;
			if(pair.second < f->min || pair.second > f->max)
				return e.type+"."+pair.first+" out of range";
		}
		return "";
	}

	ss_ check_refs(const Entity &e)
	{
		const TypeSchema *s = find_schema(e.type);
		auto is_a = [&](int32_t id, const char *type){
			auto it = m_ents.find(id);
			return it != m_ents.end() && it->second.type == type;
		};
		for(const IntField &f : s->ints){
			if(!f.ref)
				continue;
			int32_t v = e.ints.at(f.name);
			if(v == 0 && f.optional)
				continue;
			if(!is_a(v, f.ref))
				return e.type+"."+f.name+" is not a "+f.ref;
		}
		for(const ListField &f : s->lists){
			if(!f.ref){
				for(int32_t v : e.lists.at(f.name))
					if(v < -MAX_COORD || v > MAX_COORD)
						return e.type+"."+f.name+" out of range";
				continue;
			}
			set_<int32_t> seen;
			for(int32_t v : e.lists.at(f.name)){
				if(!is_a(v, f.ref))
					return e.type+"."+f.name+" holds something that is not a "+
							f.ref;
				if(!seen.insert(v).second)
					return e.type+"."+f.name+" holds an id twice";
			}
		}
		return "";
	}

	// What an entity whose references hold must also be
	ss_ check_rules(const Entity &e)
	{
		if(e.type == "wall" && e.ints.at("a") == e.ints.at("b"))
			return "A wall needs two different nodes";
		if(e.type == "instance"){
			const Entity &def = m_ents[e.ints.at("def")];
			int32_t kind = def.ints.at("kind");
			bool hosted = kind == DK_OPENING || kind == DK_DOOR ||
					kind == DK_WINDOW;
			int32_t host = e.ints.at("host");
			if(hosted != (host != 0))
				return hosted ? "An opening needs a wall" :
						"Only openings, doors and windows go in a wall";
			// It fits the wall it is put in. Checked when the instance
			// changes, not when the wall does: a wall shortened under a
			// door is the user's to sort out, not a refused drag.
			if(host){
				const Entity &w = m_ents[host];
				const Entity &a = m_ents[w.ints.at("a")];
				const Entity &b = m_ents[w.ints.at("b")];
				double dx = b.ints.at("x") - a.ints.at("x");
				double dz = b.ints.at("z") - a.ints.at("z");
				double len = std::sqrt(dx * dx + dz * dz);
				double along = e.ints.at("along");
				double half = def.ints.at("w") / 2.0;
				if(along - half < 0 || along + half > len)
					return "It does not fit its wall";
			}
		}
		if(e.type == "definition" && e.ints.at("kind") == DK_PROFILE)
			return check_profile(m_ents[e.id]);
		// [FP_LIGHTS_ELEC] Retired: a switch is a switch box now
		if(e.type == "definition" && e.ints.at("kind") == DK_SWITCH)
			return "There are no Switch objects any more: a light switch is "
					"a switch box (Electrical), controlling ceiling boxes that "
					"link lamps";
		if(e.type == "ebox")
			return check_ebox(e);
		// Checked when the group changes and when one of its objects does
		if(e.type == "objgroup"){
			const sv_<int32_t> &mem = e.lists.at("members");
			if(mem.size() < 2)
				return "A group needs two objects or more";
			m_check_work += mem.size();
			for(int32_t id : mem){
				const Entity &i = m_ents[id];
				if(i.ints.at("host") != 0)
					return "A door, window or opening is not grouped";
				if(i.ints.at("layout") != m_ents[mem[0]].ints.at("layout"))
					return "A group's objects are on one floor: move the "
							"whole group, or ungroup it first";
				if(group_of(id) != e.id)
					return "An object is in one group at most";
			}
		}
		if(e.type == "circuit"){
			const Entity &board = m_ents[e.ints.at("board")];
			if(board.ints.at("role") != EB_BOARD)
				return "A circuit's board must be a board";
			if((e.ints.at("kind") == 1) != (e.ints.at("section") == 4))
				return "A data circuit is CAT5E, and only a data circuit";
			return check_circuit(e.id);
		}
		if(e.type == "erun"){
			if(e.ints.at("a") == e.ints.at("b"))
				return "A run needs two different boxes";
			if(e.lists.at("pts").size() % 2)
				return "A run's points are x, z pairs";
			ss_ err = check_route(e);
			if(!err.empty())
				return err;
			return check_circuit(e.ints.at("circuit"));
		}
		return "";
	}

	// The instance id's objgroup: 0 none, -1 two or more. Past
	// MAX_CHECK_WORK the map is left part made, for apply() to refuse.
	int32_t group_of(int32_t id)
	{
		if(!m_groups_made){
			m_groups_made = true;
			for(auto &pair : m_ents){
				if(++m_check_work > MAX_CHECK_WORK)
					break;
				if(pair.second.type != "objgroup")
					continue;
				for(int32_t m : pair.second.lists.at("members")){
					auto it = m_groups.find(m);
					if(it == m_groups.end())
						m_groups[m] = pair.first;
					else
						it->second = -1;
					if(++m_check_work > MAX_CHECK_WORK)
						break;
				}
			}
		}
		auto it = m_groups.find(id);
		return it == m_groups.end() ? 0 : it->second;
	}

	// [FP_PROFILE] A profile's outline is a simple polygon of 3 to
	// MAX_PROFILE_POINTS points within the definition's size bounds; its
	// w and h are set to its extent
	ss_ check_profile(Entity &e)
	{
		const sv_<int32_t> &v = e.lists.at("pts");
		size_t n = v.size() / 2;
		if(v.size() % 2 || n < 3 || n > MAX_PROFILE_POINTS)
			return "A profile's outline is 3 to "+itos(MAX_PROFILE_POINTS)+
					" points, x, y pairs";
		auto X = [&](size_t i){ return (int64_t)v[i % n * 2]; };
		auto Y = [&](size_t i){ return (int64_t)v[i % n * 2 + 1]; };
		int64_t x0 = X(0), y0 = Y(0), x1 = x0, y1 = y0, area = 0;
		for(size_t i = 0; i < n; i++){
			area += X(i) * Y(i + 1) - X(i + 1) * Y(i);
			x0 = std::min(x0, X(i));
			x1 = std::max(x1, X(i));
			y0 = std::min(y0, Y(i));
			y1 = std::max(y1, Y(i));
		}
		if(x0 < -100000 || x1 > 100000 || y0 < -20000 || y1 > 20000 ||
				x1 - x0 > 100000 || y1 - y0 > 20000)
			return "A profile is at most 100 m wide and 20 m high";
		if(area == 0)
			return "A profile's outline has no area";
		// The edges' pairs below
		m_check_work += n * n / 2;
		// Which side of a->b p is: 1 left, -1 right, 0 on its line
		auto side = [&](size_t a, size_t b, size_t p){
			int64_t c = (X(b) - X(a)) * (Y(p) - Y(a)) -
					(Y(b) - Y(a)) * (X(p) - X(a));
			return (c > 0) - (c < 0);
		};
		// p on the segment a-b, given it is on its line
		auto within = [&](size_t a, size_t b, size_t p){
			return std::min(X(a), X(b)) <= X(p) && X(p) <= std::max(X(a), X(b)) &&
					std::min(Y(a), Y(b)) <= Y(p) && Y(p) <= std::max(Y(a), Y(b));
		};
		for(size_t i = 0; i < n; i++){
			// A point given twice, or an edge folding back over the last
			int64_t ux = X(i + 1) - X(i), uy = Y(i + 1) - Y(i);
			int64_t wx = X(i + 2) - X(i + 1), wy = Y(i + 2) - Y(i + 1);
			if((ux == 0 && uy == 0) || (side(i, i + 1, i + 2) == 0 &&
					ux * wx + uy * wy < 0))
				return "A profile's outline may not cross itself";
			// No two edges but neighbours meet
			for(size_t k = i + 2; k < n; k++){
				if((k + 1) % n == i)
					continue;
				int s1 = side(i, i + 1, k), s2 = side(i, i + 1, k + 1);
				int s3 = side(k, k + 1, i), s4 = side(k, k + 1, i + 1);
				if((s1 * s2 < 0 && s3 * s4 < 0) ||
						(s1 == 0 && within(i, i + 1, k)) ||
						(s2 == 0 && within(i, i + 1, k + 1)) ||
						(s3 == 0 && within(k, k + 1, i)) ||
						(s4 == 0 && within(k, k + 1, i + 1)))
					return "A profile's outline may not cross itself";
			}
		}
		e.ints["w"] = (int32_t)(x1 - x0);
		e.ints["h"] = (int32_t)(y1 - y0);
		return "";
	}

	// [FP_ELECTRICAL] A wall's a end, its direction and its length
	bool wall_line(int32_t id, double &ax, double &az, double &ux, double &uz,
			double &len)
	{
		const Entity &w = m_ents[id];
		const Entity &a = m_ents[w.ints.at("a")];
		const Entity &b = m_ents[w.ints.at("b")];
		ax = a.ints.at("x");
		az = a.ints.at("z");
		double dx = b.ints.at("x") - ax, dz = b.ints.at("z") - az;
		len = std::sqrt(dx * dx + dz * dz);
		if(len <= 0)
			return false;
		ux = dx / len;
		uz = dz / len;
		return true;
	}

	// Where a box is in its layout's plan: on its wall's line, or its own
	void box_xz(const Entity &e, double &x, double &z)
	{
		x = e.ints.at("x");
		z = e.ints.at("z");
		double ax, az, ux, uz, len;
		if(e.ints.at("wall") && wall_line(e.ints.at("wall"), ax, az, ux, uz, len)){
			x = ax + ux * e.ints.at("along");
			z = az + uz * e.ints.at("along");
		}
	}

	// Whether the floor's or the ceiling's cavity (field "cavity_floor" or
	// "cavity_ceiling") is installable at x, z in a layout: the smallest
	// room there says, else the layout
	bool cavity_at(int32_t layout, double x, double z, const char *field)
	{
		if(!m_shapes_made){
			m_shapes_made = true;
			for(auto &pair : m_ents){
				const Entity &r = pair.second;
				m_check_work++;
				if(r.type != "room")
					continue;
				const sv_<int32_t> &ns = r.lists.at("nodes");
				RoomShape s{&r, 0, 0, 1e18, 1e18, -1e18, -1e18, {}};
				for(int32_t n : ns){
					auto it = m_ents.find(n);
					if(it == m_ents.end() || (!s.pts.empty() &&
							it->second.ints.at("layout") != s.layout))
						break;
					s.layout = it->second.ints.at("layout");
					s.pts.push_back({(double)it->second.ints.at("x"),
							(double)it->second.ints.at("z")});
				}
				m_check_work += ns.size();
				if(s.pts.size() != ns.size() || s.pts.size() < 3)
					continue;
				for(size_t i = 0, j = s.pts.size() - 1; i < s.pts.size(); j = i++){
					const auto &a = s.pts[i], &b = s.pts[j];
					s.area += a.first * b.second - b.first * a.second;
					s.x0 = std::min(s.x0, a.first);
					s.z0 = std::min(s.z0, a.second);
					s.x1 = std::max(s.x1, a.first);
					s.z1 = std::max(s.z1, a.second);
				}
				s.area = std::fabs(s.area);
				m_shapes.push_back(std::move(s));
			}
		}
		const Entity *best = nullptr;
		double best_area = 0;
		for(const RoomShape &s : m_shapes){
			if(s.layout != layout || x < s.x0 || x > s.x1 || z < s.z0 ||
					z > s.z1 || m_check_work > MAX_CHECK_WORK)
				continue;
			m_check_work += s.pts.size();
			bool inside = false;
			for(size_t i = 0, j = s.pts.size() - 1; i < s.pts.size(); j = i++){
				const auto &a = s.pts[i], &b = s.pts[j];
				if((a.second > z) != (b.second > z) && x < (b.first - a.first) *
						(z - a.second) / (b.second - a.second) + a.first)
					inside = !inside;
			}
			if(inside && (!best || s.area < best_area)){
				best = s.room;
				best_area = s.area;
			}
		}
		int32_t own = best ? best->ints.at(field) : 0;
		if(own)
			return own == 1;
		auto l = m_ents.find(layout);
		return l != m_ents.end() && l->second.ints.at(field) == 1;
	}

	// Checked when the box changes, not when its wall or a cavity flag
	// does, as an opening's fit: a wall's cavity turned off under a flush
	// box is the user's to sort out
	ss_ check_ebox(const Entity &e)
	{
		int32_t wall = e.ints.at("wall");
		if(wall){
			const Entity &a = m_ents[m_ents[wall].ints.at("a")];
			if(a.ints.at("layout") != e.ints.at("layout"))
				return "A box is on a wall of its own layout";
			double ax, az, ux, uz, len;
			if(!wall_line(wall, ax, az, ux, uz, len) ||
					e.ints.at("along") < 0 || e.ints.at("along") > len)
				return "The box is not on its wall";
		}
		if(wall && e.ints.at("place") != 0)
			return "A box in the attic or the crawl space is off the walls";
		// (an existing one is where it is, cavity or not)
		if(e.ints.at("surface") == 0 && e.ints.at("exist") == 0 &&
				e.ints.at("unchecked") == 0){
			if(wall && m_ents[wall].ints.at("cavity") != 1)
				return "A flush box needs an installable cavity, and wall "+
						itos(wall)+" has none: make it a surface box";
			double x, z;
			box_xz(e, x, z);
			if(!wall && e.ints.at("place") == 0 &&
					!cavity_at(e.ints.at("layout"), x, z, "cavity_ceiling"))
				return "A flush box needs an installable cavity, and the "
						"ceiling here has none: make it a surface box";
		}
		// A controller's outputs, as electrical.lua's CONTROLLERS has them
		const int32_t role = e.ints.at("role");
		if(!e.lists.at("lamps").empty() && role != EB_CEILING)
			return "Only a ceiling box links lamps";
		const int32_t outputs = role == EB_SWITCH || role == EB_CABINET ?
				e.ints.at("gangs") : role == EB_THERMOSTAT ? 1 : 0;
		if(role == EB_SWITCH && outputs > 2)
			return "A switch box has one or two gangs";
		for(const char *f : {"mode", "order"}){
			const sv_<int32_t> &l = e.lists.at(f);
			bool bad = l.size() > (size_t)EB_OUTPUTS;
			for(int32_t v : l)
				bad = bad || v < 0 || v > (ss_(f) == "mode" ? 3 : 999);
			if(bad)
				return "A box's "+ss_(f)+" is a small number an output";
		}
		for(int32_t g = 1; g <= EB_OUTPUTS; g++){
			const sv_<int32_t> &l = e.lists.at(EB_CONTROLS[g - 1]);
			if(l.empty())
				continue;
			if(g > outputs)
				return "Only a switch, a thermostat or a cabinet's contactor "
						"controls loads, one list an output";
			for(int32_t id : l){
				int32_t r = m_ents[id].ints.at("role");
				if(r != EB_OUTLET && r != EB_DEVICE && r != EB_CEILING &&
						r != EB_EQUIPMENT)
					return "An output controls loads: outlets, devices, ceiling "
							"and equipment boxes";
			}
		}
		// Moved, its runs' routes as a run's own edit checks them
		m_check_work += m_ents.size();
		for(auto &pair : m_ents){
			const Entity &r = pair.second;
			if(r.type == "erun" && (r.ints.at("a") == e.id ||
					r.ints.at("b") == e.id)){
				ss_ err = check_route(r);
				if(!err.empty())
					return err;
			}
		}
		return "";
	}

	// A run's route goes where there is an installable cavity: a wall's
	// at the boxes on walls and along every wall it passes; the floor's or
	// the ceiling's at every point and the middle of each segment. An
	// existing conduit goes where it is.
	ss_ check_route(const Entity &e)
	{
		const int32_t route = e.ints.at("route");
		if(route > 2 || e.ints.at("exist_conduit") == 1 ||
				e.ints.at("unchecked") == 1)
			return "";
		const Entity &a = m_ents[e.ints.at("a")];
		const Entity &b = m_ents[e.ints.at("b")];
		const int32_t layout = a.ints.at("layout");
		// Its path in a's plan: a, its points, and b on the same floor
		sv_<std::pair<double, double>> pts;
		double x, z;
		box_xz(a, x, z);
		pts.push_back({x, z});
		const sv_<int32_t> &p = e.lists.at("pts");
		for(size_t i = 0; i + 1 < p.size(); i += 2)
			pts.push_back({(double)p[i], (double)p[i + 1]});
		box_xz(b, x, z);
		const bool riser = b.ints.at("layout") != layout;
		if(!riser)
			pts.push_back({x, z});
		if(route == 0){
			const ss_ none = " has no installable cavity for the run: route it "
					"on the surface";
			for(const Entity *box : {&a, &b}){
				int32_t w = box->ints.at("wall");
				if(w && m_ents[w].ints.at("cavity") != 1)
					return "Wall "+itos(w)+none;
			}
			// A wall it runs along: 300 mm or more of a segment within the
			// wall's thickness of its line, at under 30 degrees to it
			// simplified: the thickness either side, whatever its justify
			m_check_work += m_ents.size();
			for(auto &pair : m_ents){
				const Entity &w = pair.second;
				double ax, az, ux, uz, len;
				if(m_check_work > MAX_CHECK_WORK)
					return "";
				if(w.type != "wall" || w.ints.at("cavity") == 1 ||
						m_ents[w.ints.at("a")].ints.at("layout") != layout ||
						!wall_line(w.id, ax, az, ux, uz, len))
					continue;
				m_check_work += pts.size();
				const double band = w.ints.at("thickness");
				for(size_t i = 0; i + 1 < pts.size(); i++){
					// The segment in the wall's frame: t along, s across
					const double px = pts[i].first - ax, pz = pts[i].second - az;
					const double qx = pts[i + 1].first - pts[i].first;
					const double qz = pts[i + 1].second - pts[i].second;
					const double t0 = px * ux + pz * uz, s0 = pz * ux - px * uz;
					const double dt = qx * ux + qz * uz, ds = qz * ux - qx * uz;
					const double l = std::sqrt(dt * dt + ds * ds);
					if(l < 300 || std::fabs(ds) > l * 0.5)
						continue;
					// The part of it inside the wall's band
					double lo = 0, hi = 1;
					auto clip = [&](double p0, double d, double mn, double mx){
						if(d == 0){
							if(p0 < mn || p0 > mx)
								hi = -1;
							return;
						}
						double u0 = (mn - p0) / d, u1 = (mx - p0) / d;
						lo = std::max(lo, std::min(u0, u1));
						hi = std::min(hi, std::max(u0, u1));
					};
					clip(t0, dt, 0, len);
					clip(s0, ds, -band, band);
					if((hi - lo) * l >= 300)
						return "Wall "+itos(w.id)+none;
				}
			}
			return "";
		}
		const char *field = route == 1 ? "cavity_floor" : "cavity_ceiling";
		const char *what = route == 1 ? "floor" : "ceiling";
		if(riser && !cavity_at(b.ints.at("layout"), x, z, field))
			return ss_("The ")+what+" has no installable cavity at the run's "
					"end: route it on the surface";
		for(size_t i = 0; i < pts.size(); i++){
			double mx = pts[i].first, mz = pts[i].second;
			bool ok = cavity_at(layout, mx, mz, field);
			if(ok && i + 1 < pts.size())
				ok = cavity_at(layout, (mx + pts[i + 1].first) / 2,
						(mz + pts[i + 1].second) / 2, field);
			if(!ok)
				return ss_("The ")+what+" has no installable cavity along the "
						"run: route it on the surface";
		}
		return "";
	}

	// A circuit's runs: a power circuit's a tree (no loop) from its own
	// board, which no other board's run reaches. A data circuit's one cable
	// ([FP_DATA_THROUGH]): its runs a chain from an RJ45 outlet to another
	// through junction boxes. Drawn a run at a time, a chain may stand
	// open (an end at a junction box, or in pieces), which the client
	// warns of; refused is what no later run can make right.
	ss_ check_circuit(int32_t id)
	{
		auto done = m_circuits_checked.find(id);
		if(done != m_circuits_checked.end())
			return done->second;
		if(!m_circuit_runs_made){
			m_circuit_runs_made = true;
			m_check_work += m_ents.size();
			for(auto &pair : m_ents)
				if(pair.second.type == "erun")
					m_circuit_runs[pair.second.ints.at("circuit")].push_back(
							&pair.second);
		}
		return m_circuits_checked[id] = circuit_error(m_ents[id],
				m_circuit_runs[id]);
	}
	ss_ circuit_error(const Entity &c, const sv_<const Entity*> &runs)
	{
		bool data = c.ints.at("kind") == 1;
		std::map<int32_t, int32_t> up, runs_at;
		std::function<int32_t(int32_t)> root = [&](int32_t v){
			auto it = up.find(v);
			if(it == up.end() || it->second == v)
				return v;
			return it->second = root(it->second);
		};
		// ([FP_EL_UNCHECKED] an unchecked run as if it were not there, an
		// unchecked box out of the rules about the boxes)
		for(const Entity *r : runs){
			if(r->ints.at("unchecked") == 1)
				continue;
			for(const char *end : {"a", "b"}){
				const Entity &x = m_ents[r->ints.at(end)];
				if(x.ints.at("role") == EB_BOARD && x.id != c.ints.at("board") &&
						x.ints.at("unchecked") == 0)
					return "A run of a circuit goes to its own board only";
			}
			runs_at[r->ints.at("a")]++;
			runs_at[r->ints.at("b")]++;
			int32_t a = root(r->ints.at("a")), b = root(r->ints.at("b"));
			if(a == b)
				return data ? "A data circuit is one cable: no loops" :
						"The runs of circuit "+itos(c.ints.at("number"))+
						" would make a loop: a circuit's runs are a tree";
			up[a] = b;
		}
		if(!data)
			return "";
		int rj45 = 0;
		for(auto &pair : runs_at){
			const Entity &x = m_ents[pair.first];
			if(x.ints.at("unchecked") == 1)
				continue;
			bool junction = x.ints.at("role") == EB_JUNCTION,
					rj = x.ints.at("role") == EB_OUTLET && x.ints.at("outlet") == 1;
			if(pair.second > 2)
				return "A data circuit is one cable: no branches";
			if(pair.second == 2 && !junction)
				return "A data circuit passes only through junction boxes";
			if(!junction && !rj)
				return "A data circuit's ends are RJ45 outlets";
			rj45 += rj;
		}
		return rj45 > 2 ? "A data circuit is one cable: two RJ45 ends at most" : "";
	}
};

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
				"fp:branch_point", "fp:agent", "fp:favourite"})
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
				"You are viewing: switch to Editing in the menu" :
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
		plan->m_idle = 0;
		send(peer_id, "fp:entered", pack(plan->m_name));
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
		sv_<Entity> all;
		for(auto &pair : plan->m_ents)
			all.push_back(pair.second);
		send(peer_id, "fp:snapshot", pack(all));
		send(peer_id, "fp:images", pack(plan->m_images));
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
		for(const ExportImage &im : f.images){
			if(!valid_image_name(im.name) || !image_names.insert(im.name).second
					|| im.data.size() > MAX_IMAGE_BYTES ||
					!image_matches_name(im.name, im.data))
				return refuse("The file has a picture that a plan cannot "
						"use");
		}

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

	void on_batch(const network::Packet &packet)
	{
		Plan *plan = plan_of(packet.sender);
		if(!plan)
			return;
		Peer &peer = m_peers[packet.sender];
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

	// ---- [FP_MCP] **Agents**: a user's own agentic tool works on the
	// plans their account may open, through MCP (POST /api/v1/mcp,
	// accounts/mcp.h, Kit's endpoint's plumbing), by an agent token of
	// theirs (My account, Connect an agent...) or a sign-in's (OAuth,
	// accounts/oauth.h). A plan's role decides, as for the user: a viewer's
	// agent reads, an editor's edits; the Host's reach to every plan only
	// with an admin token. An agent's edit goes through what a client's
	// does (on_batch()'s checks, apply()) and is shown at once to those in
	// the plan, said in its chat as the agent's. What the client derives
	// (the electrical design's conductors, groups, warnings and listing,
	// the rooms' areas) and its pictures come from the server's camera
	// (accounts/mcp.h), a client of the server's own running this app's
	// client Lua: started at an agent's first get_view or get_derived,
	// stopped unused for BUILDAT_CAMERA_IDLE_S (180), a viewer of the
	// plan it is put in, unseen by the people there.
	// simplified: the camera always, never a user's own client: a user's
	// window is never moved or redrawn for an agent; the cost is the
	// camera's start, some 5 to 20 s, at an agent's first picture
	accounts::mcp::Endpoint m_mcp;
	accounts::mcp::Waits m_mcp_waits;
	accounts::mcp::Camera m_cam = accounts::mcp::Camera(MODULE);
	// The camera's work, one at a time: an agent's call, by its wait's key
	struct CamJob
	{
		size_t key = 0;
		ss_ plan;
		json::Value q;
		bool sent = false;
		int64_t since = 0;
	};
	std::deque<CamJob> m_jobs;
	size_t m_next_job = 1;
	float m_cam_timer = 0;
	// [FP_MCP] An agent's own edits, to undo: each entity it changed as it
	// was and as the edit left it, by "<account>\n<token>\n<plan>", the last
	// 50; an account's at most AGENT_UNDO_BYTES (as stored), its newest edit
	// kept whatever its size. A token revoked or banned, its undo goes.
	struct AgentStep
	{
		int32_t id = 0;
		bool had = false, has = false;
		Entity before, after;
	};
	std::map<ss_, std::deque<sv_<AgentStep>>> m_agent_undo;
	// An account's agents' op_budget, by name: those below OPS_BURST
	std::map<ss_, double> m_agent_ops;

	static bool same_ent(const Entity &a, const Entity &b)
	{
		return a.type == b.type && a.ints == b.ints && a.strs == b.strs &&
				a.lists == b.lists;
	}

	static json::Value ent_json(const Entity &e)
	{
		json::Value o = json::object(), ints = json::object(),
				strs = json::object(), lists = json::object();
		o.set("id", (int64_t)e.id);
		o.set("type", e.type);
		for(auto &p : e.ints)
			ints.set(p.first, (int64_t)p.second);
		o.set("ints", ints);
		for(auto &p : e.strs)
			strs.set(p.first, p.second);
		if(!e.strs.empty())
			o.set("strs", strs);
		for(auto &p : e.lists){
			json::Value a = json::array();
			for(int32_t v : p.second)
				a.append((int64_t)v);
			lists.set(p.first, a);
		}
		if(!e.lists.empty())
			o.set("lists", lists);
		return o;
	}

	// The schema as the agent reads it: per type, ints {name: [min, max,
	// default, the type it refers to or null]}, strs {name: default},
	// lists {name: the type its ids are of, or null for plain numbers}
	static json::Value schema_json()
	{
		json::Value out = json::object();
		for(const TypeSchema &s : SCHEMA){
			json::Value t = json::object(), ints = json::object(),
					strs = json::object(), lists = json::object();
			for(const IntField &f : s.ints){
				json::Value a = json::array();
				a.append((int64_t)f.min);
				a.append((int64_t)f.max);
				a.append((int64_t)f.def);
				a.append(f.ref ? json::Value(f.ref) : json::null());
				ints.set(f.name, a);
			}
			for(const StrField &f : s.strs)
				strs.set(f.name, f.def);
			for(const ListField &f : s.lists)
				lists.set(f.name, f.ref ? json::Value(f.ref) : json::null());
			t.set("ints", ints);
			t.set("strs", strs);
			t.set("lists", lists);
			if(s.singleton)
				t.set("singleton", true);
			out.set(s.type, t);
		}
		return out;
	}

	// An entity's layout (its floor): its own, its node's, its box's; 0
	// for what is of the whole plan
	static int32_t layout_of(Plan &plan, const Entity &e)
	{
		auto ref = [&](int32_t id) -> const Entity* {
			auto it = plan.m_ents.find(id);
			return it == plan.m_ents.end() ? nullptr : &it->second;
		};
		auto in = [&](const Entity *x, const char *k) -> int32_t {
			if(!x)
				return 0;
			auto it = x->ints.find(k);
			return it == x->ints.end() ? 0 : it->second;
		};
		// (a wall's node a, a run's box a)
		if(e.type == "wall" || e.type == "erun")
			return in(ref(in(&e, "a")), "layout");
		if(e.type == "room"){
			auto l = e.lists.find("nodes");
			return l == e.lists.end() || l->second.empty() ? 0 :
					in(ref(l->second[0]), "layout");
		}
		if(e.type == "layout")
			return e.id;
		return in(&e, "layout");
	}

	// The plan an agent named, with its role there: nullptr and why not.
	// The same answer for a plan there is none of and one not open to it.
	Plan* agent_plan(const accounts::Interface::AgentToken &at,
			const json::Value &args, ss_ &role, ss_ &why)
	{
		const ss_ name = json::jstr(args, "plan");
		const bool exists = valid_plan_name(name) && plan_exists(name);
		// The Host's reach to every plan only by an admin token
		role = exists ? role_in(plan_meta(name), at.name,
				at.scope == "admin") : "";
		if(role.empty()){
			why = "No plan \""+name.substr(0, 40)+"\" open to "+at.name+
					" (list_plans lists them)";
			return nullptr;
		}
		Plan *plan = open_plan(name, false);
		if(!plan)
			why = "Could not open the plan "+name;
		return plan;
	}

	// ops in the client's own format: [{op, ent: {id, type, ints, strs,
	// lists}}]; "" or why not
	static ss_ parse_ops(const json::Value &a, sv_<Op> &ops)
	{
		if(!a.is_array() || a.size() == 0)
			return "ops: a list of {op, ent} (create, set or delete)";
		if(a.size() > MAX_OPS_PER_BATCH)
			return "Too many operations in one batch (2000 at most)";
		for(unsigned i = 0; i < a.size(); i++){
			const json::Value &o = a.at(i), &e = o.get("ent");
			const ss_ at = "ops["+itos(i)+"]";
			const ss_ k = json::jstr(o, "op");
			Op op;
			op.op = k == "create" ? 0 : k == "set" ? 1 : k == "delete" ? 2 : 9;
			if(op.op == 9)
				return at+".op: create, set or delete";
			if(!e.is_object() || !e.get("id").is_number())
				return at+".ent: an object with an id (a new one's negative)";
			const int64_t id = json::jint(e, "id");
			if(id < INT32_MIN || id > INT32_MAX)
				return at+".ent.id out of range";
			op.ent.id = (int32_t)id;
			op.ent.type = json::jstr(e, "type");
			if(op.op == 0 && op.ent.type.empty())
				return at+".ent.type: what a new one is (get_plan's schema)";
			const json::Value &ints = e.get("ints"), &strs = e.get("strs"),
					&lists = e.get("lists");
			if((!ints.is_undefined() && !ints.is_object()) ||
					(!strs.is_undefined() && !strs.is_object()) ||
					(!lists.is_undefined() && !lists.is_object()))
				return at+".ent: ints, strs and lists are objects";
			if(ints.is_object())
				for(json::Iterator it(ints); it; ++it){
					// (past int64's range jint() gives the default: refused)
					const int64_t v = json::jint(ints, it.ckey(), INT64_MAX);
					if(!(*it).is_number() || v < INT32_MIN || v > INT32_MAX)
						return at+".ent.ints."+it.key()+": a whole number";
					op.ent.ints[it.key()] = (int32_t)v;
				}
			if(strs.is_object())
				for(json::Iterator it(strs); it; ++it){
					if(!(*it).is_string())
						return at+".ent.strs."+it.key()+": a text";
					op.ent.strs[it.key()] = (*it).as_string();
				}
			if(lists.is_object())
				for(json::Iterator it(lists); it; ++it){
					const json::Value &l = *it;
					if(!l.is_array())
						return at+".ent.lists."+it.key()+": a list of numbers";
					sv_<int32_t> &out = op.ent.lists[it.key()];
					for(unsigned j = 0; j < l.size(); j++){
						if(!l.at(j).is_number())
							return at+".ent.lists."+it.key()+": a list of numbers";
						const double d = l.at(j).as_number();
						if(d < INT32_MIN || d > INT32_MAX)
							return at+".ent.lists."+it.key()+" out of range";
						out.push_back((int32_t)d);
					}
				}
			ops.push_back(op);
		}
		return "";
	}

	// An agent's batch, through what on_batch() checks but the editing
	// switch (an agent has no window to switch in): "" or why not. only (an
	// undo's): the entities it may change, the edit's own; one more (a wall
	// someone drew since on the agent's node, which its delete would take)
	// and nothing is changed
	ss_ agent_apply(Plan &plan, const ss_ &who, const sv_<Op> &ops,
			std::map<int32_t, int32_t> &placeholders, sv_<AgentStep> *steps,
			const set_<int32_t> *only = nullptr)
	{
		ss_ why;
		if(ops.size() > MAX_OPS_PER_BATCH)
			return "Too many operations in one batch";
		if(!(why = locked_by_other(plan, ops, 0)).empty() ||
				!(why = grows_past_limit(plan, ops, 0)).empty())
			return why;
		set_<int32_t> changed, deleted;
		Plan::Journal before;
		why = plan.apply(ops, placeholders, changed, deleted, &before, only);
		if(!why.empty())
			return why;
		const ss_ made = after_edit(plan, -1, 0, who, ops, changed, deleted);
		log_i(MODULE, "An %s by %s's agent: %zu ops%s", steps ? "edit" :
				"undo", cs(who), ops.size(), cs(made));
		send_to_plan(plan.m_name, "fp:chat", pack("*** "+who+"'s agent "+
				(steps ? "edited (" : "undid (")+itos(ops.size())+
				(ops.size() == 1 ? " change)" : " changes)")));
		if(!steps)
			return "";
		set_<int32_t> all = changed;
		all.insert(deleted.begin(), deleted.end());
		for(int32_t id : all){
			AgentStep s;
			s.id = id;
			auto b = before.find(id);
			auto a = plan.m_ents.find(id);
			s.had = b != before.end() && b->second.first;
			s.has = a != plan.m_ents.end();
			if(s.had)
				s.before = b->second.second;
			if(s.has)
				s.after = a->second;
			if(s.had || s.has)
				steps->push_back(s);
		}
		return "";
	}

	// The agent's tools: name, what it is (the agent's documentation) and
	// its input's JSON schema
	struct FpTool { const char *name, *about, *schema; };
	static const sv_<FpTool>& fp_tools()
	{
		static const sv_<FpTool> t = {
			{"list_plans",
				"The floor plans your account may open: name, owner, your role "
				"(owner, admin, editor or viewer: an editor's, owner's or admin's "
				"agent edits, a viewer's reads), how many people are in each "
				"now, when it was last edited (unix seconds, 0 not known) and "
				"whether your account starred it as a favourite. Every other "
				"tool takes one of these names as `plan`.",
				R"({"type": "object", "properties": {}})"},
			{"get_plan",
				"A plan's entities as JSON: {plan, role, can_edit, entities: [{id, "
				"type, ints: {...}, strs: {...}, lists: {...}}], schema?}. "
				"Units: millimetres for every length and coordinate (x to the "
				"right and z up the plan view, which is north unless settings."
				"north turns it; y up); angles in millidegrees "
				"(yaw 0-359999, clockwise seen from above) unless the schema says "
				"otherwise. Types: settings (one: ceiling height, the plan "
				"view's cut, the Electrical view's el_* look), layout (a floor or "
				"a building: its own coordinates moved by x, y, z and turned by "
				"yaw; nodes, instances, boxes and pictures are a layout's, in its "
				"coordinates), node (a corner: x, z), wall (between nodes a and "
				"b: thickness, justify, height 0 = full, materials), room (lists."
				"nodes, 3 or more, counter-clockwise; strs.name), definition (a "
				"shape: kind 0 box, 1 voxel volume, 2 opening, 3 door, 4 window, "
				"6 stairs (5 was the retired switch), 7 profile (an outline in "
				"lists.pts, x, y pairs in mm, 3 to 200 points, in its own frame: "
				"x across, y up from its instance's origin, x within -100 to 100 "
				"m and y within -20 to 20 m, at most 100 m wide and 20 m high; "
				"refused when it crosses itself or has no area; extruded d "
				"along its z about 0; w and h follow it); w, h, d), "
				"instance (a "
				"definition placed: x, "
				"z, yaw, offset from the floor; in a wall with host = the wall "
				"id, along = from its a end, sill; a lamp is a box of a lamp "
				"material), palette (a material: kind 4 is a lamp), ebox (an "
				"electrical box: on a wall's side 0 left / 1 right of a->b at "
				"along and height, or wall 0 off the walls at x, z, place 0 on "
				"the ceiling, 1 in the attic, 2 in the crawl space; role 0 "
				"junction, 1 switch, 2 outlet, 3 device, 4 ceiling, 5 equipment, "
				"6 board, 7 thermostat, 8 cabinet; lists.controls1..24: the "
				"loads each switch gang controls; a ceiling box's lists.lamps: "
				"its lamp instances, which a switch box controlling it turns on "
				"and off in walking mode, with or without circuits and runs; "
				"unchecked 1: out of the cavity and circuit rules and warnings), "
				"circuit (of a board: number, "
				"kind 0 power 1 data, cond bits PE 1 N 2 L1 4 L2 8 L3 16, fuse A, "
				"section 1 1.5 mm2 2 2.5 3 6.0 4 CAT5E), erun (a run of a circuit "
				"from box a to box b through lists.pts x, z pairs; route 0 wall "
				"cavity, 1 floor, 2 ceiling, 3 on a wall, 4 on the ceiling; "
				"unchecked 1: out of the route and circuit rules and warnings), "
				"image (a traced picture), viewport (a saved camera), objgroup "
				"(objects that move as one in the editor: lists.members, two or "
				"more instances not in a wall, of one layout, each in one group "
				"at most; create one to group, delete it to ungroup, its members "
				"stay; a member set alone on another layout or into a wall is "
				"refused: move the whole group, or ungroup it first). Filters: "
				"types (a list of type names), layout (a layout's id: its "
				"entities and those of the whole plan), ids. schema: true adds "
				"every type's fields: ints {name: [min, max, default, the type "
				"it refers to or null]}, strs {name: default}, lists {name: the "
				"type of its ids or null}; ask for it once before editing.",
				R"({"type": "object", "properties": {"plan": {"type": "string"},
				"types": {"type": "array", "items": {"type": "string"}},
				"layout": {"type": "integer"}, "ids": {"type": "array", "items":
				{"type": "integer"}}, "schema": {"type": "boolean"}},
				"required": ["plan"]})"},
			{"edit",
				"Changes a plan: one batch of ops, all or nothing, checked as a "
				"user's own edit is (the fields' ranges, references, what a "
				"delete takes with it, locks of things someone is dragging, the "
				"owner's limits). Each op is {op: \"create\" | \"set\" | "
				"\"delete\", ent: {id, type, ints, strs, lists}}: create takes a "
				"new negative id (-1, -2, ...) other ops of the batch may refer "
				"to, its type, and the fields it does not want at their default "
				"(a node, instance, ebox or image needs ints.layout, a layout's "
				"id); set takes the id and only the fields it changes (a list is "
				"replaced whole); delete takes the id (a wall's delete takes the "
				"doors in it; a node's its walls; a box's its runs; an "
				"instance's its objgroup when one is left). Refused, "
				"nothing changes and the answer says why. Done, it says the new "
				"entities' ids by their negative ones, and those in the plan "
				"see it at once. Example: a 4 x 3 m room on layout 5: four nodes "
				"{op: \"create\", ent: {id: -1, type: \"node\", ints: {layout: 5, "
				"x: 0, z: 0}}} ... -4, four walls {op: \"create\", ent: {id: -5, "
				"type: \"wall\", ints: {a: -1, b: -2}}} ..., and {op: \"create\", "
				"ent: {id: -9, type: \"room\", strs: {name: \"Kitchen\"}, lists: "
				"{nodes: [-1, -2, -3, -4]}}}. An outlet box on wall 12, 500 mm "
				"from its a end: {op: \"create\", ent: {id: -1, type: \"ebox\", "
				"ints: {layout: 5, wall: 12, along: 500, height: 300, role: 2}}}; "
				"a circuit of board 30: {type: \"circuit\", ints: {board: 30, "
				"number: 3, fuse: 16, section: 2}}; a run: {type: \"erun\", ints: "
				"{circuit: -2, a: 30, b: -1, route: 0}}.",
				R"({"type": "object", "properties": {"plan": {"type": "string"},
				"ops": {"type": "array", "items": {"type": "object"}}},
				"required": ["plan", "ops"]})"},
			{"undo",
				"Undoes this token's last edit in the plan (up to 50 back), if "
				"nothing it changed has been changed since by anyone and it "
				"would take nothing else with it (a wall drawn since on a node "
				"it made); refused otherwise, and then nothing changes.",
				R"({"type": "object", "properties": {"plan": {"type": "string"}},
				"required": ["plan"]})"},
			{"get_derived",
				"What the planner derives from a plan, as its own window shows "
				"it (the same code, run by the server's camera, a client of the "
				"server's own; its first call after a while starts it, 5 to 20 s, "
				"and may answer \"call again\"): {rooms: [{id, name, layout, "
				"area_m2}], electrical: {runs: [{id, name, circuit, conductors "
				"(the label the plan shows, e.g. \"PE N L1 2T(A)\"), text, count, "
				"cable, buy_cable, section, conduit, length_mm}], boxes: [{id, "
				"name, inserts}], groups (the control groups: name, letter, "
				"circuit, chain, loads), warnings: [{kind, id, text}], listing "
				"(To buy: [{kind, item, qty, unit, notes}]), listing_csv (the "
				"same CSV the Circuits window's Export gives)}}.",
				R"({"type": "object", "properties": {"plan": {"type": "string"}},
				"required": ["plan"]})"},
			{"get_view",
				"A picture of a plan (PNG), drawn by the server's camera (a "
				"client of the server's own: no user's window is touched; its "
				"first call after a while starts it, 5 to 20 s, and may answer "
				"\"call again\"). view \"2d\": the plan view centred at cx, cz "
				"(mm) showing span mm from top to bottom (default: the whole "
				"floor; x grows to the right, z up the picture), electrical true for the Electrical view's layer, and "
				"settings to override the View panel's for this picture: el_sym "
				"(symbol size in plan mm, 0 auto), el_text (label text mm), "
				"el_objects (0 normal, 1 dim, 2 faint, 3 hidden), el_walls (0-2), "
				"el_outline, el_labels (bits 1 conductors, 2 cable, 4 circuit, 8 "
				"length, 16 box height, 32 box name, 64 switch inserts, 128 "
				"legend), el_warn, el_circuit (0 all, -1 power, -2 data, n that "
				"circuit), el_exist (existing parts 0 as the rest, 1 grey, 2 "
				"hidden). view \"3d\": a camera at pos [x, y, z] mm (y up from "
				"the floor), looking at look_at [x, y, z] or by yaw and pitch "
				"in degrees (pitch 90 straight down; default: from above the "
				"floor's middle); lit as the plan is (sun, windows, lamps): "
				"ceilings are not seen from above, and a room with no window "
				"or lamp is dark, so look into a room from inside it. "
				"layout: the floor (default the first). w, h: "
				"pixels, 64 to 1024 (800 x 600).",
				R"({"type": "object", "properties": {"plan": {"type": "string"},
				"view": {"enum": ["2d", "3d"]}, "layout": {"type": "integer"},
				"w": {"type": "integer"}, "h": {"type": "integer"},
				"cx": {"type": "number"}, "cz": {"type": "number"},
				"span": {"type": "number"}, "electrical": {"type": "boolean"},
				"settings": {"type": "object"},
				"pos": {"type": "array", "items": {"type": "number"}},
				"look_at": {"type": "array", "items": {"type": "number"}},
				"yaw": {"type": "number"}, "pitch": {"type": "number"}},
				"required": ["plan"]})"},
			{"show",
				"Points your own clients that are in the plan at something: "
				"ids selected and the plan view moved to them, or the plan view "
				"centred at x, z (mm) on layout, span mm tall; text, a line "
				"shown to you there. Says how many of your clients it reached "
				"(0 when you have none in that plan).",
				R"({"type": "object", "properties": {"plan": {"type": "string"},
				"ids": {"type": "array", "items": {"type": "integer"}},
				"layout": {"type": "integer"}, "x": {"type": "number"},
				"z": {"type": "number"}, "span": {"type": "number"},
				"text": {"type": "string"}}, "required": ["plan"]})"},
		};
		return t;
	}

	void on_http(const network::HttpRequest &r)
	{
		if(r.path != "/api/v1/mcp")
			return;
		if(!m_mcp.call){
			m_mcp.module = MODULE;
			m_mcp.server_name = "buildat-floorplanner";
			m_mcp.on_off = [](){};
			m_mcp.on_banned = [this](const ss_ &id){ drop_agent_undo(id); };
			m_mcp.instructions = [](const accounts::Interface::AgentToken &at){
				return "Buildat "+ss_(BUILDAT_VERSION)+" floor planner. You are "+
						at.name+"'s agent, with "+at.name+"'s roles in the plans: "
						"list_plans, then get_plan (schema: true once) to read one, "
						"edit to change it (all or nothing, as the user's own "
						"edit), undo for your last edit, get_derived for what the "
						"planner derives (areas, the electrical listing and "
						"warnings), get_view for a picture, show to point the "
						"user's own window at something. Lengths are millimetres.";
			};
			m_mcp.list = [](const accounts::Interface::AgentToken&,
					json::Value &list){
				for(const FpTool &t : fp_tools()){
					json::Value o = json::object();
					o.set("name", t.name);
					o.set("description", t.about);
					o.set("inputSchema", json::load_string(t.schema));
					list.append(o);
				}
			};
			m_mcp.has_tool = [](const ss_ &name){
				for(const FpTool &t : fp_tools())
					if(name == t.name)
						return true;
				return false;
			};
			m_mcp.call = [this](const accounts::Interface::AgentToken &at,
					const ss_ &name, const json::Value &args,
					accounts::mcp::Call &c){
				agent_call(at, name, args.is_object() ? args : json::object(), c);
			};
		}
		m_mcp.serve(m_server, r, m_mcp_waits);
	}

	void agent_call(const accounts::Interface::AgentToken &at, const ss_ &name,
			const json::Value &args, accounts::mcp::Call &c)
	{
		auto fail = [&](const ss_ &why){
			c.text = why;
			c.failed = true;
		};
		if(name == "list_plans"){
			json::Value list = json::array();
			for(const auto &r : plan_rows(at.name, at.scope == "admin")){
				json::Value o = json::object();
				o.set("name", r.first.name);
				o.set("owner", r.first.owner);
				o.set("role", r.first.role);
				o.set("here", (int64_t)r.first.here);
				o.set("edited", r.second);
				o.set("favourite", r.first.star == 2);
				list.append(o);
			}
			c.text = list.stringify();
			return;
		}
		ss_ role, why;
		Plan *plan = agent_plan(at, args, role, why);
		if(!plan)
			return fail(why);
		const ss_ undo_key = at.name+"\n"+at.id+"\n"+plan->m_name;
		if(name == "get_plan"){
			set_<ss_> types;
			set_<int32_t> ids;
			const json::Value &tl = args.get("types"), &il = args.get("ids");
			for(unsigned i = 0; tl.is_array() && i < tl.size(); i++)
				if(tl.at(i).is_string())
					types.insert(tl.at(i).as_string());
			for(unsigned i = 0; il.is_array() && i < il.size(); i++)
				if(il.at(i).is_number())
					ids.insert((int32_t)il.at(i).as_number());
			const int64_t layout = json::jint(args, "layout");
			json::Value out = json::object(), ents = json::array();
			out.set("plan", plan->m_name);
			out.set("role", role);
			out.set("can_edit", role_edits(role));
			for(auto &p : plan->m_ents){
				const Entity &e = p.second;
				if((!types.empty() && !types.count(e.type)) ||
						(!ids.empty() && !ids.count(e.id)))
					continue;
				if(layout){
					const int32_t l = layout_of(*plan, e);
					if(l && l != layout)
						continue;
				}
				ents.append(ent_json(e));
			}
			out.set("entities", ents);
			if(args.get("schema").is_true())
				out.set("schema", schema_json());
			c.text = out.stringify();
			return;
		}
		if(name == "edit" || name == "undo"){
			if(!role_edits(role))
				return fail("You are a viewer of the plan "+plan->m_name+
						": "+at.name+"'s agent cannot edit it");
			sv_<Op> ops;
			if(name == "edit"){
				why = parse_ops(args.get("ops"), ops);
				if(!why.empty())
					return fail(why);
			}
			auto &undo = m_agent_undo[undo_key];
			if(name == "undo"){
				if(undo.empty())
					return fail("Nothing of this token's to undo in "+
							plan->m_name);
				// Each as the edit left it, or the undo is not done
				for(const AgentStep &s : undo.back()){
					auto it = plan->m_ents.find(s.id);
					const bool has = it != plan->m_ents.end();
					if(has != s.has || (has && !same_ent(it->second, s.after))){
						undo.pop_back();
						return fail("Not undone: entity "+itos(s.id)+" has "
								"changed since your edit (someone else's edit, or "
								"a later one of yours undone first). Nothing "
								"changed; that edit is off the undo list.");
					}
				}
				// Back as it was: the deleted restored, the made deleted, the
				// changed set to what they were
				for(const AgentStep &s : undo.back()){
					Op op;
					op.ent.id = s.id;
					if(s.had && !s.has){
						op.op = 3;
						op.ent = s.before;
					} else if(!s.had){
						op.op = 2;
					} else {
						op.op = 1;
						op.ent.ints = s.before.ints;
						op.ent.strs = s.before.strs;
						op.ent.lists = s.before.lists;
					}
					ops.push_back(op);
				}
			}
			std::map<int32_t, int32_t> placeholders;
			sv_<AgentStep> steps;
			// An undo changes the edit's own entities and nothing more
			set_<int32_t> own;
			for(const Op &op : ops)
				own.insert(op.ent.id);
			auto budget = m_agent_ops.emplace(at.name, OPS_BURST).first;
			if(budget->second < ops.size())
				return fail("Too many operations; slow down");
			plan->m_check_work = 0;
			why = agent_apply(*plan, at.name, ops, placeholders,
					name == "edit" ? &steps : nullptr,
					name == "undo" ? &own : nullptr);
			budget->second -= ops.size() + plan->m_check_work / CHECK_WORK_AN_OP;
			if(!why.empty())
				return fail("Refused, nothing changed: "+why);
			if(name == "undo"){
				undo.pop_back();
				c.text = "Undone: "+itos(ops.size())+" entities as they were "
						"before your edit";
				return;
			}
			undo.push_back(steps);
			if(undo.size() > 50)
				undo.pop_front();
			// Past the account's AGENT_UNDO_BYTES, its other plans' and
			// tokens' go, then this one's oldest
			const ss_ mine = at.name+"\n";
			auto size = [](const sv_<AgentStep> &st){
				uint64_t n = 0;
				for(const AgentStep &s : st)
					n += Plan::ent_bytes(s.before) + Plan::ent_bytes(s.after);
				return n;
			};
			auto in = [&](std::map<ss_, std::deque<sv_<AgentStep>>>::iterator it){
				return it != m_agent_undo.end() &&
						it->first.compare(0, mine.size(), mine) == 0;
			};
			uint64_t total = 0;
			for(auto it = m_agent_undo.lower_bound(mine); in(it); ++it)
				for(const auto &st : it->second)
					total += size(st);
			for(auto it = m_agent_undo.lower_bound(mine);
					in(it) && total > AGENT_UNDO_BYTES;){
				if(it->first == undo_key){
					++it;
					continue;
				}
				for(const auto &st : it->second)
					total -= size(st);
				it = m_agent_undo.erase(it);
			}
			while(total > AGENT_UNDO_BYTES && undo.size() > 1){
				total -= size(undo.front());
				undo.pop_front();
			}
			json::Value out = json::object(), ph = json::object(),
					changed = json::array(), deleted = json::array();
			for(auto &p : placeholders)
				ph.set(itos(p.first), (int64_t)p.second);
			for(const AgentStep &s : steps)
				(s.has ? changed : deleted).append((int64_t)s.id);
			out.set("done", true);
			out.set("ids", ph);
			out.set("changed", changed);
			out.set("deleted", deleted);
			c.text = out.stringify();
			return;
		}
		if(name == "show"){
			json::Value q = json::object();
			const json::Value &il = args.get("ids");
			json::Value ids = json::array();
			for(unsigned i = 0; il.is_array() && i < il.size() && i < 1000; i++)
				if(il.at(i).is_number())
					ids.append((int64_t)il.at(i).as_number());
			q.set("ids", ids);
			for(const char *k : {"layout", "x", "z", "span"})
				if(args.get(k).is_number())
					q.set(k, json::jint(args, k));
			const ss_ text = json::jstr(args, "text").substr(0, 300);
			q.set("text", at.name+"'s agent"+(text.empty() ? ss_() : ": "+text));
			int n = 0;
			for(auto &p : m_peers)
				if(p.second.name == at.name && p.second.plan == plan->m_name &&
						!p.second.camera){
					send(p.first, "fp:show", q.stringify());
					n++;
				}
			c.text = n == 0 ? "None of "+at.name+"'s clients is in the plan "+
					plan->m_name+": nothing shown" : "Shown in "+itos(n)+
					(n == 1 ? " client" : " clients");
			return;
		}
		// get_derived, get_view: the camera's
		json::Value q = args.deepcopy();
		q.set("kind", name == "get_view" ? "view" : "derived");
		if(name == "get_view"){
			const int64_t w = json::jint(args, "w", 800), h = json::jint(args,
					"h", 600);
			if(w < 64 || h < 64 || w > 1024 || h > 1024)
				return fail("w and h: 64 to 1024 pixels");
			q.set("w", w);
			q.set("h", h);
			const ss_ v = json::jstr(args, "view", "2d");
			if(v != "2d" && v != "3d")
				return fail("view: \"2d\" or \"3d\"");
			q.set("view", v);
			const json::Value &st = args.get("settings");
			json::Value set = json::object(), none = json::object();
			if(!st.is_undefined() && !st.is_object())
				return fail("settings: an object of the View panel's el_* "
						"fields");
			for(json::Iterator it(st.is_object() ? st : none); it; ++it){
				const IntField *f = nullptr;
				for(const IntField &ff : find_schema("settings")->ints)
					if(it.key() == ff.name && it.key().compare(0, 3, "el_") == 0)
						f = &ff;
				const int64_t val = json::jint(st, it.ckey(), INT64_MIN);
				if(!f || val < f->min || val > f->max)
					return fail("settings."+it.key()+": not a View panel field "
							"or out of its range (get_plan's schema: settings)");
				set.set(it.key(), val);
			}
			q.set("settings", set);
		}
		const ss_ cam_why = m_cam.start(m_server, true);
		if(!cam_why.empty())
			return fail("No server camera: "+cam_why);
		CamJob j;
		j.key = m_next_job++;
		j.plan = plan->m_name;
		q.set("key", (int64_t)j.key);
		j.q = q;
		j.since = interface::os::time_us();
		m_jobs.push_back(j);
		c.defer = j.key;
		c.late = m_cam.ready ? "Still drawing after 8 s: call again" :
				"The server's camera is starting (it was not running; its "
				"start takes 5 to 20 s): call again in 10 s";
	}

	// The camera's work and its life, each tick
	void agents_tick(float dtime)
	{
		m_cam.read_answers(m_server);
		m_mcp_waits.tick(m_server, "Still going after 8 s: call again");
		const int64_t now = interface::os::time_us();
		while(!m_jobs.empty()){
			CamJob &j = m_jobs.front();
			// Answered already (late, or its agent gone): dropped unless the
			// camera has it, which answers it into nothing
			if(!m_mcp_waits.count(j.key) && (!j.sent ||
					now - j.since > 20000000)){
				m_jobs.pop_front();
				continue;
			}
			if(!j.sent && !m_cam.running){
				m_mcp_waits.answer(m_server, j.key, "The server's camera did not "
						"start: "+(m_cam.failed.empty() ? ss_("it stopped") :
						m_cam.failed), true);
				m_jobs.pop_front();
				continue;
			}
			if(!j.sent && m_cam.ready && m_peers.count(m_cam.peer)){
				Plan *plan = open_plan(j.plan, false);
				if(!plan){
					m_mcp_waits.answer(m_server, j.key, "Could not open the plan "+
							j.plan, true);
					m_jobs.pop_front();
					continue;
				}
				m_cam.pace(false);
				if(m_peers[m_cam.peer].plan != j.plan)
					enter_plan(m_cam.peer, plan);
				j.sent = true;
				j.since = now;
				m_cam.used = now;
				send(m_cam.peer, "fp:agent", j.q.stringify());
			}
			break;
		}
		m_cam.pace(m_cam.ready && m_jobs.empty() && now - m_cam.used > 2000000);
		m_cam_timer += dtime;
		if(!m_cam.running || m_cam_timer < 1.0f)
			return;
		m_cam_timer = 0;
		const ss_ why = m_cam.allowed(m_server, true);
		if(!why.empty())
			m_cam.stop(m_server, why);
		else if(!m_cam.ready && now - m_cam.started > m_cam.JOIN_US)
			m_cam.stop(m_server, "not in "+itos(m_cam.JOIN_US / 1000000)+" s "
					"after its start");
		else if(m_cam.ready && m_jobs.empty() &&
				now - m_cam.used > m_cam.idle_us())
			m_cam.stop(m_server, "unused for "+itos(m_cam.idle_us() / 1000000)+
					" s");
	}

	// The camera's answer: "<key> <failed 0|1> <text's bytes>\n<text><PNG>"
	void on_agent_answer(const network::Packet &packet)
	{
		if(!m_cam.peer || packet.sender != m_cam.peer || m_jobs.empty() ||
				!m_jobs.front().sent)
			return;
		const ss_ &d = packet.data;
		const size_t nl = d.find('\n');
		unsigned long long key = 0, len = 0;
		int failed = 0;
		if(nl == ss_::npos || sscanf(d.substr(0, nl).c_str(), "%llu %d %llu",
				&key, &failed, &len) != 3 || key != m_jobs.front().key ||
				len > d.size() - nl - 1)
			return;
		sv_<ss_> pngs;
		if(d.size() > nl + 1 + len)
			pngs.push_back(d.substr(nl + 1 + len));
		m_mcp_waits.answer(m_server, key, d.substr(nl + 1, len), failed != 0,
				pngs);
		m_jobs.pop_front();
		m_cam.used = interface::os::time_us();
	}
};

extern "C" {
	BUILDAT_EXPORT void* createModule_main(interface::Server *server){
		return (void*)(new Module(server));
	}
}
}
// vim: set noet ts=4 sw=4:
