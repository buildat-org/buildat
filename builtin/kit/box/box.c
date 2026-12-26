/* http://www.apache.org/licenses/LICENSE-2.0
** Copyright 2026 Perttu Ahola <celeron55@gmail.com>
**
** [KIT] The Kit box: Lua 5.1 (lua/, a copy whose luaconf.h throws by a
** trap) in a server .wasm, which builtin/kit runs in src/wasm/engine.cpp's
** sandbox and meter. Component code runs here and nowhere else.
**
** One export, box_call(): the host's request is taken with call_input,
** the answer given with call_output, "O" and JSON, or "E" and an error.
**   "D<name>\0<source>"  a component type: its file run in an environment
**                        of its own; answers its declaration (the file's
**                        table, functions as the names in "handlers")
**   "R<lua literal>"     a handler run: {type, handler, id, pos, yaw, params,
**                        state, args, nargs, player, and the player's
**                        inventory: items (Kit's counts), inv = {type,
**                        id, params, state} (the replacing provider, or the
**                        player entity's own kit/inventory) or inv_self;
**                        [KIT] stage 4d: player_id (the player entity),
**                        names {by = name}, made {id...}, players (a type's
**                        `reads_players`), next_id and sizes {"prefab:<name>" |
**                        "entity:<id>" = entities a copy makes};
**                        [KIT_VOXEL_STATES] box {sx, sy, sz} (its
**                        voxel_box) and voxels {names, ids} (reads_voxels:
**                        each cell's name's index, 0 not loaded);
**                        [KIT_RTS] world_voxels (its type's: c:voxel_at
**                        and c:voxels_at ask the host, box_voxels);
**                        [KIT_PANEL_PARENT] panel (the panel it is in);
**                        [KIT_TOOLS_1] is_player (it is on a player's
**                        entity); [KIT_SCENE_PACKAGES] player_scene,
**                        listed (a type's `listed`)}; answers
**                        its effects, {set = {{key, value}...} (a table
**                        changed in place too), emit = {{output,
**                        value}...}, voxel = name, voxels = {{x, y, z,
**                        name}...} (c:set_voxels), voxels_at = {{x, y, z,
**                        name}...} (c:set_voxels_at), after = {{name,
**                        seconds (-1: taken back), player | null}...},
**                        teleport = {x, y, z} (or {} with an entity or
**                        a scene alone: its spawner),
**                        teleport_yaw = degrees, teleport_scene = name,
**                        teleport_entity = id, [KIT_CTF] move = {x, y,
**                        z, fall} (c:move), speed = {{player, factor}...}
**                        (c:speed), [KIT_BODY_VARS] body_var = {{player,
**                        key, value (none: cleared)[, true: public,
**                        [KIT_MOVE_DRAW]]}...} (c:body_var),
**                        [KIT_CARRY_ATTACH] attach = {player,
**                        bone, x, y, z} | false (c:attach, c:detach);
**                        the request's regions = {{id, team,
**                        rules, o, n}...} (a type's `reads_regions`: c:region_at)
**                        (looking that way, level), sessions =
**                        {{"start", {player id...} | null} | {"move",
**                        player id, session} | {"end", session}...}
**                        ([KIT_SESSIONS_1]; the request's session is the
**                        one it runs in), items = {item = n}
**                        (the player's list after inventory calls),
**                        inv_set = {{key, value}...} (the provider's
**                        state), spawn = {{ref, pos|null, id}...}, remove
**                        = {id...}, send = {{id, input, value[, by]}...},
**                        log = {line...}, app = {{what, value}...}, build =
**                        {entities, voxels} (on_build's: a prefab's
**                        members, [KIT_GENERATORS]; its request's
**                        max_children and entities), generate = {{id,
**                        params}...} (c:generate), [KIT_CTF] died = {by, type},
**                        respawn_waiting = true | {player...}, hurt = {{player, amount,
**                        fraction, type}...}, explode = {{x, y, z, radius,
**                        power, kill, hurt, share, friendly_fire,
**                        type}...}, hit = {...} (modify_hit's
**                        returned hit, [KIT_TOOLS_1]), sounds = {{name,
**                        everywhere, to}...} (c:sound, [KIT_SOUNDS]), vibrate
**                        = {{by, {ms...}}...} (c:vibrate), effects =
**                        {{...}...} (c:effect), events = {{kind}...} (c:event,
**                        [KIT_PARTICLES])}; a call into
**                        the provider (inv) is marked by "P" before it and
**                        "p" after it, ahead of the answer
**   "L<source>"          [KIT] stage 4h: the movement library
**                        (client_lua/move.lua), before the types
**   "N<number>"          math.random's seed (the host's clock)
**   "B<n> <ms>\0<lua literal>"  [KIT_BUILD_SLICED] an "R" request's run
**                        (on_build's) as build n, in a coroutine of its
**                        own: run until it ends ("O", its answer) or has
**                        run <ms> ms ("Y", nothing: a count hook yielded
**                        it); "Y<n> <ms>" runs it on, "X<n>" drops it.
**                        Between them other requests run as ever: a
**                        build keeps nothing of the box's but its own
**                        Lua. simplified: its type's file's upvalues are
**                        the type's, a handler between two slices sees
**                        and may change them (a per-call copy if one
**                        ever relies on them)
**   "S<lua literal>"     a body's steps: {type, params, state, inputs, dt,
**                        sub, world (move.lua's snapshot)}; answers the
**                        state after them ([KIT_PLANE] stage 4: s.events
**                        the steps' events; a step past STEP_CAP errs
**                        "too slow"). A movement's file (D) is run with
**                        move.lua's math; its events are a run of the
**                        handler "@events" (args: the list), its outputs
** A Lua error traps the call (no setjmp in this wasm). The host then calls
** box_recover(), which unwinds the Lua state as a longjmp to box_call's
** protected call would have, and answers "E" and the message; 0 from it
** (a trap that was not a Lua error: the meter, memory) means the state is
** not to be trusted, and the host starts a new box.
** simplified: one protected level. A pcall inside Lua could not catch (its
** C frames are gone with the trap), so components get no pcall, xpcall or
** coroutines; a loadstring's syntax error ends the whole call. A build's
** coroutine is the runtime's own (a trap in it unwinds the main state, the
** coroutine dead). */
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "lua/lua.h"
#include "lua/lauxlib.h"
#include "lua/lualib.h"
#include "lua/lstate.h"
#include "lua/ldo.h"
#include "lua/lfunc.h"
#include "interface/wasm_server_api.h"

static lua_State *L;
static int g_pending; /* a Lua error's status, thrown and not recovered */
static lua_State *g_thrower; /* the thread it was thrown in */
static struct {
	ptrdiff_t top, ci, errfunc;
	unsigned short nCcalls;
	lu_byte allowhook;
} g_entry;
static void *g_stack_top;

static void *get_sp(void)
{
	void *p;
	__asm__ volatile(".globaltype __stack_pointer, i32\n\t"
			"global.get __stack_pointer\n\tlocal.set %0" : "=r"(p));
	return p;
}
static void set_sp(void *p)
{
	__asm__ volatile(".globaltype __stack_pointer, i32\n\t"
			"local.get %0\n\tglobal.set __stack_pointer" :: "r"(p));
}

/* The C stack is the linker's 64 KiB below the top: an error past 48 of
** them, while there is room left to raise it */
int box_stack_low(void)
{
	return g_stack_top && (char*)get_sp() < (char*)g_stack_top - (48 << 10);
}

void box_throw(struct lua_State *l, int status)
{
	g_pending = status;
	g_thrower = l;
	__builtin_trap();
}

static void out(char kind, const char *s, size_t n)
{
	char *b = (char*)malloc(n + 1);
	if(!b){
		buildat_call_output("Eout of memory", 14);
		return;
	}
	b[0] = kind;
	memcpy(b + 1, s, n);
	buildat_call_output(b, (unsigned)(n + 1));
	free(b);
}

static int l_log(lua_State *l)
{
	size_t n;
	const char *s = luaL_checklstring(l, 1, &n);
	buildat_log(s, (unsigned)n);
	return 0;
}

/* A mark in the answer: "P" as a call into the replacing inventory
** provider starts, "p" as it ends. A call the meter stops leaves the last
** one, so the host knows whose run it was ([KIT] stage 4c) */
static int l_mark(lua_State *l)
{
	size_t n;
	const char *s = luaL_checklstring(l, 1, &n);
	buildat_call_output(s, (unsigned)n);
	return 0;
}

/* [KIT_RTS] box_voxels(id, x0, y0, z0, sx, sy, sz): a box of the World's
** cells as entity id's scene has them, asked of the host (buildat_call,
** WasmBox::query: "<id> <x0> <y0> <z0> <sx> <sy> <sz>"; its answer the
** names, each ending in '\n', a '\0', then each cell's index in them as 2
** bytes, little-endian, 0 not loaded): a table of their names in box order
** ("" not loaded), or nil when the host refused */
static int l_voxels(lua_State *l)
{
	char q[160];
	int n = snprintf(q, sizeof q, "%.0f %.0f %.0f %.0f %.0f %.0f %.0f",
			luaL_checknumber(l, 1), luaL_checknumber(l, 2),
			luaL_checknumber(l, 3), luaL_checknumber(l, 4),
			luaL_checknumber(l, 5), luaL_checknumber(l, 6),
			luaL_checknumber(l, 7));
	unsigned cap = 16384;
	char *b = NULL;
	int got = -1;
	for(int i = 0; i < 2; i++){
		free(b);
		b = (char*)malloc(cap);
		if(!b)
			luaL_error(l, "out of memory");
		got = buildat_call("kit", 3, "voxels", 6, q, (unsigned)n, b, cap);
		if(got < 0 || (unsigned)got <= cap)
			break;
		cap = (unsigned)got;
	}
	if(got < 0 || (unsigned)got > cap){
		free(b);
		lua_pushnil(l);
		return 1;
	}
	/* The names (from 1) in a table on the stack, then the cells */
	lua_newtable(l);
	int names = lua_gettop(l), k = 0, at = 0;
	while(at < got && b[at] != 0){
		int e = at;
		while(e < got && b[e] != '\n')
			e++;
		lua_pushlstring(l, b + at, (size_t)(e - at));
		lua_rawseti(l, names, ++k);
		at = e + 1;
	}
	at++;
	int cells = (got - at) / 2;
	lua_createtable(l, cells, 0);
	for(int i = 0; i < cells; i++){
		const int ix = (unsigned char)b[at + 2 * i] |
				(unsigned char)b[at + 2 * i + 1] << 8;
		if(ix >= 1 && ix <= k)
			lua_rawgeti(l, names, ix);
		else
			lua_pushliteral(l, "");
		lua_rawseti(l, -2, i + 1);
	}
	free(b);
	return 1;
}

static int l_floor(lua_State *l)
{
	lua_pushnumber(l, floor(luaL_checknumber(l, 1)));
	return 1;
}
static int l_ceil(lua_State *l)
{
	lua_pushnumber(l, ceil(luaL_checknumber(l, 1)));
	return 1;
}
static int l_sqrt(lua_State *l)
{
	lua_pushnumber(l, sqrt(luaL_checknumber(l, 1)));
	return 1;
}
static int l_sin(lua_State *l)
{
	lua_pushnumber(l, sin(luaL_checknumber(l, 1)));
	return 1;
}
static int l_cos(lua_State *l)
{
	lua_pushnumber(l, cos(luaL_checknumber(l, 1)));
	return 1;
}
static int l_atan(lua_State *l)
{
	lua_pushnumber(l, atan(luaL_checknumber(l, 1)));
	return 1;
}
static int l_atan2(lua_State *l)
{
	lua_pushnumber(l, atan2(luaL_checknumber(l, 1), luaL_checknumber(l, 2)));
	return 1;
}
static int l_fmod(lua_State *l)
{
	lua_pushnumber(l, fmod(luaL_checknumber(l, 1), luaL_checknumber(l, 2)));
	return 1;
}
/* xorshift64*, one sequence for the box, seeded by the host's "N" as the
** box is made (the clock: [KIT_MAP_ROTATION_LEFTOVERS], "random" no longer
** the same after each start). simplified: not seeded per instance */
static unsigned long long g_rand = 0x9e3779b97f4a7c15ull;
static int l_seed(lua_State *l)
{
	const unsigned long long s = (unsigned long long)luaL_checknumber(l, 1);
	/* (never 0: xorshift stays there) */
	g_rand = (s ^ 0x9e3779b97f4a7c15ull) ? s ^ 0x9e3779b97f4a7c15ull : 1;
	return 0;
}
static int l_random(lua_State *l)
{
	g_rand ^= g_rand >> 12;
	g_rand ^= g_rand << 25;
	g_rand ^= g_rand >> 27;
	const double r = (double)((g_rand * 2685821657736338717ull) >> 11) *
			(1.0 / 9007199254740992.0);
	switch(lua_gettop(l)){
	case 0:
		lua_pushnumber(l, r);
		return 1;
	case 1: {
		const int u = luaL_checkint(l, 1);
		luaL_argcheck(l, 1 <= u, 1, "interval is empty");
		lua_pushnumber(l, floor(r * u) + 1);
		return 1; }
	default: {
		const int lo = luaL_checkint(l, 1), up = luaL_checkint(l, 2);
		luaL_argcheck(l, lo <= up, 2, "interval is empty");
		lua_pushnumber(l, floor(r * (up - lo + 1)) + lo);
		return 1; }
	}
}

/* [KIT_PLANE] stage 4: a movement's step past STEP_CAP Lua instructions (its
** world's queries counted; kit/walker's are some 5000) errs "too slow": the
** count hook, set round each step (move.lua's M.steps' guard) */
#define STEP_CAP 200000
static void cap_hook(lua_State *l, lua_Debug *ar)
{
	(void)ar;
	lua_sethook(l, NULL, 0, 0);
	// (no luaL_error: its place would be move.lua's, not the step's)
	lua_pushfstring(l, "too slow: a step past %d instructions", STEP_CAP);
	lua_error(l);
}
static int l_cap(lua_State *l)
{
	if(lua_toboolean(l, 1))
		lua_sethook(l, cap_hook, LUA_MASKCOUNT, STEP_CAP);
	else
		lua_sethook(l, NULL, 0, 0);
	return 0;
}

/* [KIT_BUILD_SLICED] A build's coroutine yields from its count hook once
** its slice's time is up: looked at every SLICE_COUNT instructions, and
** not inside a C function's call back into Lua or a metamethod (Lua 5.1
** cannot yield there: the next look). The hook is the coroutine's own; a
** body's step cap (the main state's) is another */
#define SLICE_COUNT 1000
static unsigned g_slice_end; /* buildat_time_ms() it yields at */
static void slice_hook(lua_State *l, lua_Debug *ar)
{
	(void)ar;
	if(l->nCcalls <= l->baseCcalls &&
			(int)(buildat_time_ms() - g_slice_end) >= 0)
		lua_yield(l, 0);
}
static int l_slice(lua_State *l)
{
	lua_State *co = lua_tothread(l, 1);
	luaL_argcheck(l, co != NULL, 1, "a coroutine");
	g_slice_end = buildat_time_ms() + (unsigned)luaL_checkint(l, 2);
	lua_sethook(co, slice_hook, LUA_MASKCOUNT, SLICE_COUNT);
	return 0;
}

/* [KIT_PIECES] box_dice(n): 1...n by the host's random source ("dice <n>") */
static int l_dice(lua_State *l)
{
	char q[32], b[16];
	const int n = snprintf(q, sizeof q, "dice %d", luaL_checkint(l, 1));
	const int got = buildat_call("kit", 3, "dice", 4, q, (unsigned)n, b, sizeof b - 1);
	if(got < 1 || got > (int)sizeof b - 1)
		luaL_error(l, "no random numbers");
	b[got] = 0;
	lua_pushnumber(l, strtod(b, 0) + 1);
	return 1;
}

static const luaL_Reg MATH[] = {
	{"floor", l_floor}, {"ceil", l_ceil}, {"sqrt", l_sqrt}, {"fmod", l_fmod},
	{"sin", l_sin}, {"cos", l_cos}, {"atan", l_atan}, {"atan2", l_atan2},
	{"random", l_random}, {NULL, NULL}
};

/* The runtime's own Lua: the components' environments, the requests and
** the JSON of the answers */
static const char PRELUDE[] =
"local types = {}\n"
"local told = {}\n"
"local NULL = {}\n"
"local log = box_log\n"
"local mark = box_mark\n"
"local voxels_read = box_voxels\n"
"local dice = box_dice\n"
"local smeta = getmetatable('')\n"
"smeta.__metatable = false\n"
"local math_lib = box_math\n"
"math_lib.huge = 1/0\n"
"math_lib.pi = 3.14159265358979323846\n"
"function math_lib.abs(x) x = tonumber(x) or error('number expected', 2) if x < 0 then return -x end return x end\n"
"function math_lib.min(a, ...) for i = 1, select('#', ...) do local b = select(i, ...) if b < a then a = b end end return a end\n"
"function math_lib.max(a, ...) for i = 1, select('#', ...) do local b = select(i, ...) if b > a then a = b end end return a end\n"
"local function copy(t) local r = {} for k, v in pairs(t) do r[k] = v end return r end\n"
"-- [KIT_AGENT_FEEDBACK_1117] pairs and next see through a state's proxy\n"
"-- (c.state: Lua 5.1 has no __pairs, so they listed nothing)\n"
"local proxied = setmetatable({}, {__mode = 'k'})\n"
"local function next_(t, k) return next(proxied[t] or t, k) end\n"
"local function pairs_(t) if proxied[t] then return next, proxied[t], nil end return pairs(t) end\n"
"local base = {assert = assert, error = error, ipairs = ipairs, next = next_,\n"
"	pairs = pairs_, select = select, tonumber = tonumber, tostring = tostring,\n"
"	type = type, unpack = unpack, rawequal = rawequal, rawget = rawget,\n"
"	rawset = rawset, setmetatable = setmetatable, getmetatable = getmetatable}\n"
"local function line(...)\n"
"	local t = {}\n"
"	for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end\n"
"	return table.concat(t, ' ')\n"
"end\n"
"-- [KIT_API_1] A player argument: an entity id, \"player:<id>\" or \"bot:<id>\"\n"
"-- (a by); the id, or nil\n"
"local function player_arg(p)\n"
"	if type(p) == 'number' then return p end\n"
"	if type(p) ~= 'string' then return nil end\n"
"	local id = p:match('^player:(%d+)$') or p:match('^bot:(%d+)$') or p:match('^(%d+)$')\n"
"	return id and tonumber(id)\n"
"end\n"
"local function new_env(name)\n"
"	local e = copy(base)\n"
"	e.string = copy(string)\n"
"	e.table = copy(table)\n"
"	-- (Lua 5.0's names left in 5.1's libs: not Kit's)\n"
"	e.string.gfind, e.table.foreach, e.table.foreachi = nil, nil, nil\n"
"	e.table.getn, e.table.setn = nil, nil\n"
"	e.math = copy(math_lib)\n"
"	e.print = function(...) log(name .. ': ' .. line(...)) end\n"
"	return e\n"
"end\n"
"local function esc(c)\n"
"	if c == '\"' then return '\\\\\"' end\n"
"	if c == '\\\\' then return '\\\\\\\\' end\n"
"	return string.format('\\\\u%04x', c:byte())\n"
"end\n"
"local function enc(v, out, depth)\n"
"	if depth > 32 then error('a value nested past 32 levels', 0) end\n"
"	local t = type(v)\n"
"	if v == nil or v == NULL then out[#out + 1] = 'null'\n"
"	elseif t == 'boolean' then out[#out + 1] = tostring(v)\n"
"	elseif t == 'number' then\n"
"		if v ~= v or v == 1/0 or v == -1/0 then out[#out + 1] = 'null'\n"
"		else out[#out + 1] = string.format('%.17g', v) end\n"
"	elseif t == 'string' then out[#out + 1] = '\"' .. v:gsub('[%c\"\\\\]', esc) .. '\"'\n"
"	elseif t == 'table' then\n"
"		local n = #v\n"
"		local array = next(v) == nil or n > 0\n"
"		if array then for k in pairs(v) do\n"
"			if type(k) ~= 'number' or k < 1 or k > n or k % 1 ~= 0 then array = false break end end end\n"
"		if array then\n"
"			out[#out + 1] = '['\n"
"			for i = 1, n do if i > 1 then out[#out + 1] = ',' end enc(v[i], out, depth + 1) end\n"
"			out[#out + 1] = ']'\n"
"		else\n"
"			out[#out + 1] = '{'\n"
"			local first = true\n"
"			for k, x in pairs(v) do\n"
"				if type(x) ~= 'function' then\n"
"					if not first then out[#out + 1] = ',' end\n"
"					first = false\n"
"					enc(tostring(k), out, depth + 1)\n"
"					out[#out + 1] = ':'\n"
"					enc(x, out, depth + 1)\n"
"				end\n"
"			end\n"
"			out[#out + 1] = '}'\n"
"		end\n"
"	else out[#out + 1] = 'null' end\n"
"end\n"
"local function json(v) local out = {} enc(v, out, 0) return table.concat(out) end\n"
"-- The movement library (request \"L\"): the steps'; [KIT_GUIDE_STATIONS] c.aim\n"
"local move\n"
"-- [KIT_PIECES] c.board's (request \"P\")\n"
"local board_lib\n"
"local function define(name, src)\n"
"	if src:byte(1) == 27 then error(name .. ': a precompiled chunk is refused', 0) end\n"
"	local f = assert(loadstring(src, '=' .. name))\n"
"	setfenv(f, new_env(name))\n"
"	local def = f()\n"
"	if type(def) ~= 'table' then error(name .. ': the file returns no table', 0) end\n"
"	-- [KIT_PLANE] stage 4: a movement's file again with move.lua's math, as\n"
"	-- the clients run it (controls.lua), so its steps compute the same there\n"
"	if move and type(def.movement) == 'table' and type(def.step) == 'function' then\n"
"		local g = assert(loadstring('return function(math) ' .. src .. '\\nend', '=' .. name))\n"
"		setfenv(g, new_env(name))\n"
"		def = g()(copy(move.math))\n"
"		if type(def) ~= 'table' then error(name .. ': the file returns no table', 0) end\n"
"	end\n"
"	types[name], told[name] = def, {}\n"
"	local decl, handlers = {}, {}\n"
"	for k, v in pairs(def) do\n"
"		if type(v) == 'function' then handlers[#handlers + 1] = k else decl[k] = v end\n"
"	end\n"
"	decl.handlers = handlers\n"
"	return json(decl)\n"
"end\n"
"local function proxy(state, sets)\n"
"	local p = setmetatable({}, {__index = state, __newindex = function(_, k, v)\n"
"		state[k] = v\n"
"		sets[#sets + 1] = {k, v == nil and NULL or v}\n"
"	end})\n"
"	proxied[p] = state\n"
"	return p\n"
"end\n"
"-- A table in the state changed in place (c.state.t[k] = v) is a set too:\n"
"-- each table's JSON before the run, compared after it\n"
"local function in_place(state, sets)\n"
"	local was = {}\n"
"	for k, v in pairs(state) do if type(v) == 'table' then was[k] = json(v) end end\n"
"	return function()\n"
"		for k, s in pairs(was) do\n"
"			local v = rawget(state, k)\n"
"			if type(v) == 'table' and json(v) ~= s then sets[#sets + 1] = {k, v} end\n"
"		end\n"
"	end\n"
"end\n"
"local MAX_ITEMS = 1000000\n"
"local KIT_INV = {\n"
"	inventory_count = function(p, player, item) return p.items[item] or 0 end,\n"
"	inventory_add = function(p, player, item, n)\n"
"		p.items[item] = math_lib.min(MAX_ITEMS, (p.items[item] or 0) + n) return true end,\n"
"	inventory_take = function(p, player, item, n)\n"
"		local had = p.items[item] or 0\n"
"		if had < n then return false end\n"
"		p.items[item] = had > n and had - n or nil\n"
"		return true\n"
"	end,\n"
"	inventory_list = function(p, player) return copy(p.items) end,\n"
"}\n"
"local function inventory(req, fx, c)\n"
"	local player, def, p, touched, inv_done = req.player, KIT_INV, nil, false, nil\n"
"	if req.inv_self then def, p = types[req.type], c\n"
"	elseif req.inv then\n"
"		def = types[req.inv.type]\n"
"		if not def then error('no inventory provider ' .. tostring(req.inv.type), 0) end\n"
"		fx.inv_set = {}\n"
"		local st = req.inv.state or {}\n"
"		p = {id = req.inv.id, params = req.inv.params or {},\n"
"			state = proxy(st, fx.inv_set)}\n"
"		inv_done = in_place(st, fx.inv_set)\n"
"		function p:log(...) log(req.inv.type .. ' ' .. tostring(req.inv.id) .. ': ' .. line(...)) end\n"
"	else p = {items = req.items or {}} end\n"
"	local function call(h, ...)\n"
"		if not req.inv then return def[h](p, ...) end\n"
"		mark('P')\n"
"		local r = def[h](p, ...)\n"
"		mark('p')\n"
"		return r\n"
"	end\n"
"	-- [KIT_API_1] ext's player and kit_ keys are Kit's (a later Kit's\n"
"	-- ext.player: that player's inventory)\n"
"	local function ext_ok(ext, level)\n"
"		if ext == nil then return {} end\n"
"		if type(ext) ~= 'table' then error('ext is a table', level) end\n"
"		for k in pairs(ext) do\n"
"			if k == 'player' or type(k) == 'string' and k:sub(1, 4) == 'kit_' then\n"
"				error('ext.' .. k .. ' is reserved (Kit\\'s)', level) end\n"
"		end\n"
"		return ext\n"
"	end\n"
"	local function args(item, n, ext)\n"
"		-- [KIT_TOOLS_1] or an item type's <author>/<name>\n"
"		if type(item) ~= 'string' or #item > 129 or not (item:match('^[%w_]+$') and #item <= 64 or\n"
"				item:match('^[%w_]+/[%w_]+$') and #item:match('^[^/]*') <= 64 and #item:match('[^/]*$') <= 64) then\n"
"			error('an item is letters, digits and _, or an item type\\'s <author>/<name>', 4) end\n"
"		if type(n) ~= 'number' or n < 1 or n > MAX_ITEMS or n % 1 ~= 0 then\n"
"			error('a count is a whole number from 1', 4) end\n"
"		return ext_ok(ext, 5)\n"
"	end\n"
"	local inv = {}\n"
"	function inv.count(item, ext)\n"
"		ext = args(item, 1, ext)\n"
"		if not player then return 0 end\n"
"		return tonumber(call('inventory_count', player, item, ext)) or 0\n"
"	end\n"
"	function inv.change(h, item, n, ext)\n"
"		ext = args(item, n or 1, ext)\n"
"		if not player then return false end\n"
"		touched = true\n"
"		return call(h, player, item, n or 1, ext) == true\n"
"	end\n"
"	function inv.list(ext)\n"
"		ext = ext_ok(ext, 4)\n"
"		if not player then return {} end\n"
"		local l = call('inventory_list', player, ext)\n"
"		return type(l) == 'table' and copy(l) or {}\n"
"	end\n"
"	function inv.finish()\n"
"		if touched then fx.items = inv.list() end\n"
"		if inv_done then inv_done() end\n"
"	end\n"
"	return inv\n"
"end\n"
"-- Whether a table's number keys come back from JSON as text (gaps in them, or\n"
"-- words among them)\n"
"local function holes(v, depth)\n"
"	if type(v) ~= 'table' or depth > 32 then return false end\n"
"	local n, num, other = #v, false, false\n"
"	for k, x in pairs(v) do\n"
"		if type(k) == 'number' then num = true end\n"
"		other = other or type(k) ~= 'number' or k < 1 or k > n or k % 1 ~= 0\n"
"		if holes(x, depth + 1) then return true end\n"
"	end\n"
"	return num and other\n"
"end\n"
"local function run(req)\n"
"	local def = types[req.type]\n"
"	if not def then error('no component type ' .. tostring(req.type), 0) end\n"
"	local h = def[req.handler]\n"
"	-- [KIT_PLANE] stage 4: a movement's events (its steps' s.events), each\n"
"	-- \"name\" or {name, value}, its outputs\n"
"	if req.handler == '@events' then h = function(c, list)\n"
"		for _, e in ipairs(type(list) == 'table' and list or {}) do\n"
"			if type(e) == 'table' then c:emit(e[1], e[2]) else c:emit(e) end\n"
"		end\n"
"	end end\n"
"	if type(h) ~= 'function' then return '{}' end\n"
"	local state, sets, emits, fx = req.state or {}, {}, {}, {}\n"
"	local c = {id = req.id, pos = req.pos, yaw = req.yaw or 0, params = req.params or {},\n"
"		player = req.player_id, made = req.made or {}, players = req.players, teams = req.teams, scenes = req.scenes,\n"
"		linked_in = req.linked_in, children = req.children}\n"
"	-- [KIT_BOARD_START] why c.players is nil, once a type\n"
"	if not req.players then setmetatable(c, {__index = function(_, k)\n"
"		if k == 'players' and not told[req.type][1] then told[req.type][1] = true\n"
"			c:log('c.players is nil: ' .. req.type .. ' has no reads_players = true') end\n"
"	end}) end\n"
"	-- [KIT_CREATURES_8A] what is near (a type's nearby), a creature's own (creature)\n"
"	c.nearby, c.target, c.health, c.moving = req.nearby or {}, req.target, req.health, req.moving or false\n"
"	-- [KIT_SPAWN_RULE] a spawn_spots type's spots and far copies (on_timer)\n"
"	c.spots, c.far = req.spots, req.far\n"
"	-- [KIT_RTS] (4z37zzo) a reads_units type's: its scene's units\n"
"	c.units = req.units\n"
"	c.state = proxy(state, sets)\n"
"	local state_done = in_place(state, sets)\n"
"	local inv = inventory(req, fx, c)\n"
"	local names = req.names or {}\n"
"	function c:name(by) by = tostring(by) return names[by] or by end\n"
"	-- [KIT_ZONE_SHAPES] the same entity's component of a type: its parameters, a\n"
"	-- copy (written, nothing changes)\n"
"	local function deep(v)\n"
"		if type(v) ~= 'table' then return v end\n"
"		local r = {}\n"
"		for k, x in pairs(v) do r[k] = deep(x) end\n"
"		return r\n"
"	end\n"
"	function c:params_of(t)\n"
"		local p = req.siblings and req.siblings[tostring(t)]\n"
"		return p and deep(p) or nil\n"
"	end\n"
"	-- Entities: copies made, removed, signalled; the host checks each\n"
"	-- against what the component reaches\n"
"	local spawns, removes, sends, lines = {}, {}, {}, {}\n"
"	local next_id, sizes = req.next_id or 0, req.sizes or {}\n"
"	function c:spawn(t)\n"
"		if type(t) ~= 'table' then error('spawn: {prefab = name} or {entity = id}', 2) end\n"
"		local ref = t.prefab ~= nil and 'prefab:' .. tostring(t.prefab) or\n"
"			t.entity ~= nil and 'entity:' .. tostring(t.entity) or nil\n"
"		local n = ref and sizes[ref]\n"
"		if not n then error('spawn: ' .. tostring(ref) .. ' is not one it reaches', 2) end\n"
"		if #spawns >= 16 then error('spawn: 16 a run at most', 2) end\n"
"		local pos = NULL\n"
"		if t.pos ~= nil then\n"
"			if type(t.pos) ~= 'table' then error('spawn: pos is {x, y, z}', 2) end\n"
"			pos = {tonumber(t.pos[1]) or 0, tonumber(t.pos[2]) or 0, tonumber(t.pos[3]) or 0}\n"
"		end\n"
"		local id = next_id\n"
"		next_id = next_id + n\n"
"		spawns[#spawns + 1] = {ref, pos, id}\n"
"		return id\n"
"	end\n"
"	function c:remove(id)\n"
"		if #removes >= 64 then error('remove: 64 a run at most', 2) end\n"
"		removes[#removes + 1] = tonumber(id) or req.id\n"
"	end\n"
"	function c:send(id, input, value, by, opts)\n"
"		if #sends >= 64 then error('send: 64 a run at most', 2) end\n"
"		sends[#sends + 1] = {tonumber(id) or 0, tostring(input), value == nil and NULL or value, type(by) == 'string' and by or NULL,\n"
"			type(opts) == 'table' and opts.kit == false}\n"
"	end\n"
"	-- [KIT_PIECES] Its entity's board (client_lua/board.lua's L.open). An act\n"
"	-- of kit/board's own goes to its links and the game's types, one of a\n"
"	-- game's type (after the run) to the links alone\n"
"	local board, acts, own = nil, {}, req.type == 'kit/board'\n"
"	if req.board then\n"
"		local d = req.board\n"
"		d.random, d.at, d.yaw, d.by = dice, req.pos, req.yaw, req.player\n"
"		d.log = function(s) c:log(s) end\n"
"		d.on_act = own and function(name, place, v, by)\n"
"			c:emit(name, place, by or d.by)\n"
"			c:send(c.id, name, v, by or d.by, {kit = false})\n"
"		end or function(name, place) acts[#acts + 1] = {name, place} end\n"
"		board = board_lib.open(d)\n"
"		c.board = board\n"
"	end\n"
"	-- kit/board's question to the game's rules (a type on its entity): what\n"
"	-- the function returned, asked for a player (by) and a piece. Kit's own\n"
"	-- (board.rules, board:ask; not in the API): only kit/board's runs have them\n"
"	local asker\n"
"	if own then\n"
"		local r = req.rules\n"
"		board.rules = r and {off = r.off, stuck = r.stuck, spots_for = types[r.type].spots_for ~= nil, may_move = types[r.type].may_move ~= nil} or {}\n"
"		function board:ask(h, by, p, m)\n"
"			local f = r and types[r.type][h]\n"
"			if type(f) ~= 'function' then return nil end\n"
"			if not asker then\n"
"				asker = {id = req.id, params = r.params or {}, state = r.state or {}, now = req.now or 0,\n"
"					players = req.players, name = c.name, board = board}\n"
"				function asker:log(...) log(r.type .. ' ' .. tostring(req.id) .. ': ' .. line(...)) end\n"
"			end\n"
"			board.view = by\n"
"			p = board:piece(p)\n"
"			if m then m.piece = p end\n"
"			mark('P')\n"
"			local a, b\n"
"			if m then a, b = f(asker, m, by) else a, b = f(asker, p, by) end\n"
"			mark('p')\n"
"			board.view = nil\n"
"			return a, b\n"
"		end\n"
"	end\n"
"	function c:count(item, ext) return inv.count(item, ext) end\n"
"	function c:has(item, n, ext) return inv.count(item, ext) >= (tonumber(n) or 1) end\n"
"	function c:add(item, n, ext) return inv.change('inventory_add', item, n, ext) end\n"
"	function c:take(item, n, ext) return inv.change('inventory_take', item, n, ext) end\n"
"	function c:list(ext) return inv.list(ext) end\n"
"	-- [KIT_GUIDE_BOTS_2] by: as set off by that player or bot (\"player:<id>\", \"bot:<id>\")\n"
"	function c:emit(output, value, by) emits[#emits + 1] = {tostring(output), value == nil and NULL or value, type(by) == 'string' and by or nil} end\n"
"	function c:set_voxel(name) fx.voxel = tostring(name) end\n"
"	-- [KIT_SOUNDS] a project's sound played at it (everywhere: not\n"
"	-- positional); a name of \"\" or nil plays nothing\n"
"	local sounds = {}\n"
"	function c:sound(name, opts)\n"
"		if name == nil or name == '' then return end\n"
"		if opts ~= nil and type(opts) ~= 'table' then error('sound: options are {everywhere = true, to = by}', 2) end\n"
"		if #sounds >= 8 then error('sound: 8 a run at most', 2) end\n"
"		sounds[#sounds + 1] = {tostring(name), opts and opts.everywhere == true or false,\n"
"				opts and opts.to ~= nil and tostring(opts.to) or nil}\n"
"	end\n"
"	-- [KIT_SOUND_TO] One player's phone vibrated (the host and the client cap it)\n"
"	function c:vibrate(by, ms)\n"
"		if type(by) ~= 'string' then return end\n"
"		local l = {}\n"
"		for i, n in ipairs(type(ms) == 'table' and ms or {ms or 40}) do\n"
"			if i > 5 or type(n) ~= 'number' then error('vibrate: milliseconds, or 5 at most: on, off, on...', 2) end\n"
"			l[i] = n\n"
"		end\n"
"		local x = fx.vibrate or {}\n"
"		if #x >= 16 then error('vibrate: 16 a run at most', 2) end\n"
"		x[#x + 1] = {by, l}\n"
"		fx.vibrate = x\n"
"	end\n"
"	-- [KIT_PARTICLES] An effect (api.h; the host clamps it), an event of its own\n"
"	function c:effect(t)\n"
"		if type(t) ~= 'table' then error('effect: a table of its fields', 2) end\n"
"		local x = fx.effects or {}\n"
"		if #x >= 32 then error('effect: 32 a run at most', 2) end\n"
"		x[#x + 1] = t\n"
"		fx.effects = x\n"
"	end\n"
"	function c:event(kind)\n"
"		local x = fx.events or {}\n"
"		if #x >= 4 then error('event: 4 a run at most', 2) end\n"
"		x[#x + 1] = {tostring(kind)}\n"
"		fx.events = x\n"
"	end\n"
"	-- [KIT_VOXEL_STATES] Its voxel box: its size, its voxels (reads_voxels)\n"
"	-- in box order, and cells written in it\n"
"	c.box = req.box\n"
"	local cells_read\n"
"	function c:voxels()\n"
"		local v = req.voxels\n"
"		if not v then error('voxels: its type reads no voxel box (reads_voxels)', 2) end\n"
"		if not cells_read then\n"
"			cells_read = {}\n"
"			for i, id in ipairs(v.ids) do cells_read[i] = v.names[id] or '' end\n"
"		end\n"
"		local out = {}\n"
"		for i = 1, #cells_read do out[i] = cells_read[i] end\n"
"		return out\n"
"	end\n"
"	function c:set_voxels(cells)\n"
"		if type(cells) ~= 'table' then error('set_voxels: {{x, y, z, name}...}', 2) end\n"
"		local out = fx.voxels or {}\n"
"		for _, q in ipairs(cells) do\n"
"			if type(q) ~= 'table' then error('set_voxels: {{x, y, z, name}...}', 2) end\n"
"			if #out >= 4096 then error('set_voxels: 4096 cells a run at most', 2) end\n"
"			out[#out + 1] = {tonumber(q[1]) or -1, tonumber(q[2]) or -1, tonumber(q[3]) or -1, tostring(q[4])}\n"
"		end\n"
"		fx.voxels = out\n"
"	end\n"
"	-- [KIT_RTS] The World's cells (world_voxels = true): whole coordinates\n"
"	-- (a cell's middle), read from the host as asked (box_voxels), written\n"
"	-- as c:set_voxels' are\n"
"	local wv_cells, wv_boxes = 0, 0\n"
"	local function wv(what, level)\n"
"		if not req.world_voxels then error(what .. ': its type reads no world voxels (world_voxels = true)', level + 1) end\n"
"	end\n"
"	local function whole(v, what, level)\n"
"		v = tonumber(v)\n"
"		if not v or v ~= v or v < -1048576 or v > 1048576 then error(what .. ': coordinates are numbers', level + 1) end\n"
"		return math_lib.floor(v + 0.5)\n"
"	end\n"
"	function c:voxel_at(x, y, z)\n"
"		wv('voxel_at', 2)\n"
"		x, y, z = whole(x, 'voxel_at', 2), whole(y, 'voxel_at', 2), whole(z, 'voxel_at', 2)\n"
"		if wv_cells >= 4096 then error('voxel_at: 4096 a run at most', 2) end\n"
"		wv_cells = wv_cells + 1\n"
"		local r = voxels_read(req.id, x, y, z, 1, 1, 1)\n"
"		if not r or r[1] == '' then return nil end\n"
"		return r[1]\n"
"	end\n"
"	function c:voxels_at(o, s)\n"
"		wv('voxels_at', 2)\n"
"		if type(o) ~= 'table' or type(s) ~= 'table' then error('voxels_at: ({x0, y0, z0}, {sx, sy, sz})', 2) end\n"
"		local q = {}\n"
"		for k = 1, 3 do\n"
"			q[k] = whole(o[k], 'voxels_at', 2)\n"
"			local n = tonumber(s[k])\n"
"			if not n or n < 1 or n % 1 ~= 0 then error('voxels_at: a size is whole numbers from 1', 2) end\n"
"			q[k + 3] = n\n"
"		end\n"
"		if q[4] * q[5] * q[6] > 4096 then error('voxels_at: 4096 cells a call at most', 2) end\n"
"		if wv_boxes >= 16 then error('voxels_at: 16 a run at most', 2) end\n"
"		wv_boxes = wv_boxes + 1\n"
"		local r = voxels_read(req.id, q[1], q[2], q[3], q[4], q[5], q[6])\n"
"		if r then return r end\n"
"		r = {}\n"
"		for i = 1, q[4] * q[5] * q[6] do r[i] = '' end\n"
"		return r\n"
"	end\n"
"	function c:set_voxels_at(cells)\n"
"		wv('set_voxels_at', 2)\n"
"		if type(cells) ~= 'table' then error('set_voxels_at: {{x, y, z, name}...}', 2) end\n"
"		local out = fx.voxels_at or {}\n"
"		for _, q in ipairs(cells) do\n"
"			if type(q) ~= 'table' then error('set_voxels_at: {{x, y, z, name}...}', 2) end\n"
"			if #out >= 4096 then error('set_voxels_at: 4096 cells a run at most', 2) end\n"
"			out[#out + 1] = {whole(q[1], 'set_voxels_at', 2), whole(q[2], 'set_voxels_at', 2), whole(q[3], 'set_voxels_at', 2), tostring(q[4])}\n"
"		end\n"
"		fx.voxels_at = out\n"
"	end\n"
"	-- c:after(seconds, name, {player = id}): many an instance, by name and\n"
"	-- player; no seconds (or < 0) takes that one back\n"
"	function c:after(seconds, name, opts)\n"
"		if name ~= nil and type(name) ~= 'string' then error('after: a name is a string', 2) end\n"
"		if name and #name > 64 then error('after: a name is 64 characters at most', 2) end\n"
"		if opts ~= nil and type(opts) ~= 'table' then error('after: options are {player = id}', 2) end\n"
"		local a = fx.after or {}\n"
"		if #a >= 64 then error('after: 64 a run at most', 2) end\n"
"		local pl = opts and opts.player\n"
"		a[#a + 1] = {name or '', tonumber(seconds) or -1, pl == nil and NULL or pl}\n"
"		fx.after = a\n"
"	end\n"
"	function c:teleport(pos, opts)\n"
"		if opts ~= nil and type(opts) ~= 'table' then error('teleport: options are {yaw = degrees, scene = name, entity = id}', 2) end\n"
"		local ent = opts and tonumber(opts.entity)\n"
"		if ent == 0 then ent = nil end\n"
"		local scn = opts and type(opts.scene) == 'string' and opts.scene ~= '' and opts.scene or nil\n"
"		if type(pos) ~= 'table' and not ent and not scn then error('teleport: a position, {x, y, z}, an entity or a scene', 2) end\n"
"		local t = type(pos) == 'table' and {tonumber(pos[1]) or 0, tonumber(pos[2]) or 0, tonumber(pos[3]) or 0} or {}\n"
"		local yaw = opts and tonumber(opts.yaw)\n"
"		fx.teleport = t\n"
"		fx.teleport_yaw = yaw and yaw - yaw == 0 and yaw or nil\n"
"		fx.teleport_scene = scn\n"
"		fx.teleport_entity = ent\n"
"	end\n"
"	-- [KIT_CTF] its own entity moved (the world's position; fall: down\n"
"	-- onto the first solid below, on_fall's), a player's speed, the\n"
"	-- region deciding a cell (a type's `reads_regions`: the smallest holding it)\n"
"	function c:move(pos, opts)\n"
"		if type(pos) ~= 'table' then error('move: a position, {x, y, z}', 2) end\n"
"		if opts ~= nil and type(opts) ~= 'table' then error('move: options are {fall = true}', 2) end\n"
"		local m = {tonumber(pos[1]) or 0, tonumber(pos[2]) or 0, tonumber(pos[3]) or 0, opts and opts.fall == true or false}\n"
"		for k = 1, 3 do if m[k] ~= m[k] or m[k] - m[k] ~= 0 then error('move: a position of numbers', 2) end end\n"
"		fx.move = m\n"
"	end\n"
"	function c:speed(player, factor)\n"
"		local f = tonumber(factor)\n"
"		if not f or f ~= f or f < 0 or f > 10 then error('speed: a factor from 0 to 10', 2) end\n"
"		local s = fx.speed or {}\n"
"		if #s >= 64 then error('speed: 64 a run at most', 2) end\n"
"		s[#s + 1] = {type(player) == 'string' and player or tonumber(player) or 0, f}\n"
"		fx.speed = s\n"
"	end\n"
"	-- [KIT_BODY_VARS] a value in a player's body's state, s.vars.<key> in its steps\n"
"	-- ([KIT_MOVE_DRAW] opts.public: in every client's draw too)\n"
"	function c:body_var(player, key, value, opts)\n"
"		if type(key) ~= 'string' or #key > 32 or not key:match('^[%a_][%w_]*$') then error('body_var: a key of 1 to 32 letters, digits or _', 2) end\n"
"		local t = type(value)\n"
"		if not (value == nil or t == 'boolean' or (t == 'number' and value - value == 0) or (t == 'string' and #value <= 64)) then error('body_var: a value is a number, a boolean, a string of at most 64 bytes, or nil', 2) end\n"
"		if opts ~= nil and type(opts) ~= 'table' then error('body_var: options are {public = true}', 2) end\n"
"		local s = fx.body_var or {}\n"
"		if #s >= 64 then error('body_var: 64 a run at most', 2) end\n"
"		local who = type(player) == 'string' and player or tonumber(player) or 0\n"
"		s[#s + 1] = value ~= nil and opts and opts.public == true and {who, key, value, true} or {who, key, value}\n"
"		fx.body_var = s\n"
"	end\n"
"	-- [KIT_VEHICLE_MOVEMENTS] a parameter of a component it reaches, play's\n"
"	-- ([KIT_PLAYER_PARAMS] opts.player: that player's own; value nil: play's gone)\n"
"	function c:set_param(id, ty, param, value, opts)\n"
"		if type(ty) ~= 'string' or type(param) ~= 'string' then error('set_param: (id, type, parameter, value)', 2) end\n"
"		if opts ~= nil and type(opts) ~= 'table' then error('set_param: options are {player = by}', 2) end\n"
"		local pl = opts and opts.player\n"
"		if pl ~= nil and type(pl) ~= 'string' and type(pl) ~= 'number' then error('set_param: a player is \"player:<id>\" or an id', 2) end\n"
"		local s = fx.set_param or {}\n"
"		if #s >= 64 then error('set_param: 64 a run at most', 2) end\n"
"		s[#s + 1] = {tonumber(id) or 0, ty, param, value == nil and NULL or value, pl == nil and NULL or pl}\n"
"		fx.set_param = s\n"
"	end\n"
"	-- [KIT_CREATURES_8A] the nearest near it of a type (\"player\": a player)\n"
"	function c:nearest(ty)\n"
"		for _, n in ipairs(c.nearby) do\n"
"			if ty == 'player' and n.player then return n end\n"
"			for _, t in ipairs(n.types or {}) do if t == ty then return n end end\n"
"		end\n"
"	end\n"
"	-- where its creature goes ({to = {x, y, z}, range, speed}; nil: none)\n"
"	function c:propose_move(g)\n"
"		if g == nil then fx.propose = false return end\n"
"		if type(g) ~= 'table' or type(g.to) ~= 'table' then error('propose_move: {to = {x, y, z}, range = m, speed = factor}', 2) end\n"
"		fx.propose = {to = {tonumber(g.to[1]) or 0, tonumber(g.to[2]) or 0, tonumber(g.to[3]) or 0},\n"
"			range = tonumber(g.range) or 0, speed = tonumber(g.speed) or 1}\n"
"	end\n"
"	-- [KIT_ENT_PERF] a shot of a ranged item from its own entity (kit_play.cpp's fire_fx)\n"
"	function c:fire(t)\n"
"		if type(t) ~= 'table' or type(t.item) ~= 'string' or (type(t.at) ~= 'table' and type(t.dir) ~= 'table') then error('fire: {item = name, at = {x, y, z} | dir = {x, y, z}, from = {x, y, z}}', 2) end\n"
"		local s = fx.fire or {}\n"
"		if #s >= 8 then error('fire: 8 a run at most', 2) end\n"
"		local function v(a) return type(a) == 'table' and {tonumber(a[1]) or 0, tonumber(a[2]) or 0, tonumber(a[3]) or 0} or NULL end\n"
"		s[#s + 1] = {t.item, v(t.at), v(t.dir), v(t.from)}\n"
"		fx.fire = s\n"
"	end\n"
"	-- [KIT_RTS] (4z37zzo) an order to units, as a player's (a reads_units type's)\n"
"	function c:order(ids, o)\n"
"		if type(ids) ~= 'table' or type(o) ~= 'table' or (type(o.at) ~= 'table' and o.target == nil) then error('order: ({id...}, {at = {x, y, z}} | {target = id})', 2) end\n"
"		local s = fx.order or {}\n"
"		if #s >= 8 then error('order: 8 a run at most', 2) end\n"
"		local l = {}\n"
"		for i, id in ipairs(ids) do if i > 256 then break end l[i] = tonumber(id) or 0 end\n"
"		local at = type(o.at) == 'table' and {tonumber(o.at[1]) or 0, tonumber(o.at[2]) or 0, tonumber(o.at[3]) or 0} or NULL\n"
"		s[#s + 1] = {l, at, o.target ~= nil and (tonumber(o.target) or 0) or NULL}\n"
"		fx.order = s\n"
"	end\n"
"	-- [KIT_GUIDE_BOTS] a bot's use of an entity, as a player's; its goal\n"
"	c.goal = req.goal\n"
"	function c:use(id) fx.use = tonumber(id) end\n"
"	-- [KIT_GOAL_PRIORITIES] a bot's use of an item it has\n"
"	function c:use_item(name) fx.use_item = tostring(name) end\n"
"	-- [KIT_GUIDE_STATIONS] a bot's seat (0: none), its inputs there\n"
"	-- ({f, r, fire}: -1...1, fire held), c:leave_seat(); a gun's elevation\n"
"	-- for a target (move.lua's M.aim)\n"
"	c.seat = req.seat or 0\n"
"	-- [KIT_BOT_DRIVE] a driving bot's body ({pos, vel, yaw, top}) and path\n"
"	-- ({points = {{x, y, z}...}}), c:drive its keys\n"
"	c.body, c.path = req.body, req.path\n"
"	function c:drive(t)\n"
"		if type(t) ~= 'table' then error('drive: {f = -1...1, r = -1...1, fire = bool}', 2) end\n"
"		local function n(v) v = tonumber(v) or 0 return v < -1 and -1 or v > 1 and 1 or v end\n"
"		fx.drive = {n(t.f), n(t.r), t.fire == true}\n"
"	end\n"
"	function c:leave_seat() fx.drive = false end\n"
"	c.aim = move and move.aim\n"
"	-- [KIT_CARRY_ATTACH] its own entity on a player (drawn at their body)\n"
"	function c:attach(player, opts)\n"
"		if opts ~= nil and type(opts) ~= 'table' then error('attach: options are {bone = name, offset = {x, y, z}}', 2) end\n"
"		local o = opts and type(opts.offset) == 'table' and opts.offset or {}\n"
"		local bone = opts and opts.bone or ''\n"
"		if type(bone) ~= 'string' then error('attach: a bone is a name', 2) end\n"
"		fx.attach = {type(player) == 'string' and player or tonumber(player) or 0, bone, tonumber(o[1]) or 0, tonumber(o[2]) or 0, tonumber(o[3]) or 0}\n"
"	end\n"
"	function c:detach() fx.attach = false end\n"
"	function c:region_at(pos)\n"
"		if not req.regions then error('region_at: its type reads no regions (reads_regions = true)', 2) end\n"
"		if type(pos) ~= 'table' then error('region_at: a position, {x, y, z}', 2) end\n"
"		local p = {}\n"
"		for k = 1, 3 do local v = (tonumber(pos[k]) or 0) + 0.5 p[k] = v - v % 1 end\n"
"		local best, best_v\n"
"		for _, r in ipairs(req.regions) do\n"
"			local inside = true\n"
"			if r.q then\n"
"				-- [KIT_FREE_ROTATION] a turned one: the point in its frame\n"
"				local q, v = r.q, {(tonumber(pos[1]) or 0) - r.o[1], (tonumber(pos[2]) or 0) - r.o[2], (tonumber(pos[3]) or 0) - r.o[3]}\n"
"				local x, y, z = -q[2], -q[3], -q[4]\n"
"				local tx, ty, tz = 2 * (y * v[3] - z * v[2]), 2 * (z * v[1] - x * v[3]), 2 * (x * v[2] - y * v[1])\n"
"				local l = {v[1] + q[1] * tx + y * tz - z * ty, v[2] + q[1] * ty + z * tx - x * tz, v[3] + q[1] * tz + x * ty - y * tx}\n"
"				for k = 1, 3 do local c = l[k] + 0.5 c = c - c % 1 inside = inside and c >= 0 and c < r.n[k] end\n"
"			else\n"
"				for k = 1, 3 do inside = inside and p[k] >= r.o[k] and p[k] < r.o[k] + r.n[k] end\n"
"			end\n"
"			local v = r.n[1] * r.n[2] * r.n[3]\n"
"			if inside and (not best or v < best_v) then best, best_v = r, v end\n"
"		end\n"
"		if not best then return nil end\n"
"		return {id = best.id, team = best.team, rules = copy(best.rules)}\n"
"	end\n"
"	-- [KIT] stage 6a: a call into the app's native code (the host lets\n"
"	-- only the app's own types through)\n"
"	local apps = {}\n"
"	function c:app(what, value)\n"
"		if #apps >= 8 then error('app: 8 a run at most', 2) end\n"
"		apps[#apps + 1] = {tostring(what), value == nil and NULL or value}\n"
"	end\n"
"	-- [KIT_SESSIONS_1] Sessions: the one it runs in (0: the default), and\n"
"	-- what it asks of them (the host checks the players and the sessions)\n"
"	c.session = req.session or 0\n"
"	-- [KIT_RECORDS] the round's clock (s), as the run began\n"
"	c.now = req.now or 0\n"
"	-- [KIT_MINIGAMES_FIX] the entity whose run started the session (0:\n"
"	-- none), and whether the player who set it off is out of its scene\n"
"	c.session_maker = req.session_maker or 0\n"
"	-- [KIT_LATE_JOIN] in a session the players its start took; in the\n"
"	-- default the sessions it made, {[id] = {players, taken, clock}}\n"
"	c.session_players = req.session_players or 0\n"
"	c.sessions = req.sessions or {}\n"
"	-- [KIT_TOOLS_1] whether it is on a player's entity\n"
"	c.is_player = req.is_player or false\n"
"	-- [KIT_PANEL_PARENT] the panel it is in (its parent, if a panel)\n"
"	c.panel = req.panel\n"
"	-- [KIT_CTF] a health's death of its player (c.is_player): Kit's on_died\n"
"	-- hooks, then kit/game_rules' respawn; every waiting player respawned;\n"
"	-- a player hurt; a blast (api.h)\n"
"	function c:died(by, type) fx.died = {by == nil and NULL or tostring(by), type == nil and NULL or tostring(type)} end\n"
"	-- [KIT_RACE_PIECES] a player: that one alone\n"
"	function c:respawn_waiting(player)\n"
"		if player == nil then fx.respawn_waiting = true return end\n"
"		local pid = player_arg(player)\n"
"		if not pid then error('respawn_waiting: a player is an entity id, \"player:<id>\" or \"bot:<id>\"', 2) end\n"
"		if fx.respawn_waiting == true then return end\n"
"		local l = fx.respawn_waiting or {}\n"
"		if #l >= 16 then error('respawn_waiting: 16 players a run at most', 2) end\n"
"		l[#l + 1] = pid\n"
"		fx.respawn_waiting = l\n"
"	end\n"
"	function c:hurt(player, amount)\n"
"		local h = fx.hurt or {}\n"
"		if #h >= 16 then error('hurt: 16 a run at most', 2) end\n"
"		local t = type(amount) == 'table' and amount or {amount = amount}\n"
"		local a, f = tonumber(t.amount), tonumber(t.fraction)\n"
"		if not a and not f then error('hurt: an amount, or {amount = n | fraction = f, type = name}', 2) end\n"
"		local pid = player_arg(player)\n"
"		if not pid then error('hurt: a player is an entity id, \"player:<id>\" or \"bot:<id>\"', 2) end\n"
"		h[#h + 1] = {pid, a or NULL, f or NULL, t.type == nil and NULL or tostring(t.type)}\n"
"		fx.hurt = h\n"
"	end\n"
"	function c:explode(t)\n"
"		if t ~= nil and type(t) ~= 'table' then error('explode: {at = {x, y, z}, radius, power, kill, hurt, share, friendly_fire, type}', 2) end\n"
"		t = t or {}\n"
"		local x = fx.explode or {}\n"
"		if #x >= 4 then error('explode: 4 a run at most', 2) end\n"
"		local at = type(t.at) == 'table' and t.at or req.pos or {0, 0, 0}\n"
"		local function n(v) return tonumber(v) or NULL end\n"
"		x[#x + 1] = {tonumber(at[1]) or 0, tonumber(at[2]) or 0, tonumber(at[3]) or 0, n(t.radius), n(t.power),\n"
"			n(t.kill), n(t.hurt), n(t.share), t.friendly_fire ~= false,\n"
"			t.type == nil and NULL or tostring(t.type)}\n"
"		fx.explode = x\n"
"	end\n"
"	c.player_away = req.player_away or false\n"
"	-- [KIT_SCENE_PACKAGES] the scene the player is in, the listed scenes\n"
"	c.player_scene, c.listed = req.player_scene, req.listed\n"
"	local sessions = {}\n"
"	local function session_op(t)\n"
"		if #sessions >= 8 then error('sessions: 8 calls a run at most', 3) end\n"
"		sessions[#sessions + 1] = t\n"
"	end\n"
"	function c:session_start(players, map, others)\n"
"		if map ~= nil and type(map) ~= 'string' then error('session_start: a map is the name of a scene', 2) end\n"
"		if others ~= nil and type(others) ~= 'table' then error('session_start: a list of scene names, or nil', 2) end\n"
"		if players ~= nil and type(players) ~= 'table' then error('session_start: a list of player ids, or nil', 2) end\n"
"		local l = NULL\n"
"		if players then\n"
"			l = {}\n"
"			for i, p in ipairs(players) do if i <= 64 then l[i] = player_arg(p) or 0 end end\n"
"		end\n"
"		session_op({'start', l, map or NULL, others or NULL})\n"
"	end\n"
"	function c:session_move(player, id) session_op({'move', player_arg(player) or 0, tonumber(id) or 0}) end\n"
"	function c:session_end(id, result) session_op({'end', tonumber(id) or c.session, result == nil and NULL or result}) end\n"
"	-- A line in the server's log at once, and the entity's own in the answer\n"
"	function c:log(...)\n"
"		local s = line(...)\n"
"		log(req.type .. ' ' .. tostring(req.id) .. ': ' .. s)\n"
"		if #lines < 20 then lines[#lines + 1] = s:sub(1, 200) end\n"
"	end\n"
"	-- [KIT_SMALL_PIECES] A seeded generator (Lehmer's), the same numbers from a\n"
"	-- seed on every server: g:next() 0...1 (never 1), g:int(a, b) a whole a...b.\n"
"	-- A generator's layout from its seed parameter (math.random is the clock's)\n"
"	function c:random(seed)\n"
"		seed = tonumber(seed) or 0\n"
"		if seed ~= seed or seed == 1/0 or seed == -1/0 then seed = 0 end\n"
"		local s = math_lib.floor(seed) % 2147483646 + 1\n"
"		-- (next ignores its self: one call a number, as a hand-written one's)\n"
"		local function nxt() s = s * 16807 % 2147483647 return (s - 1) / 2147483646 end\n"
"		local g = {next = nxt}\n"
"		function g:int(a, b)\n"
"			a, b = tonumber(a), tonumber(b)\n"
"			if not a or not b or a % 1 ~= 0 or b % 1 ~= 0 or b < a then error('int(a, b): whole numbers, a <= b', 2) end\n"
"			return a + math_lib.floor(nxt() * (b - a + 1))\n"
"		end\n"
"		return g\n"
"	end\n"
"	-- [KIT_GENERATORS] on_build's children (a prefab's members 1..., the\n"
"	-- host checks them as a prefab's), their links and a voxel box\n"
"	local build = {entities = {}}\n"
"	-- ([KIT_GENERATORS] 4z37f: the type's `children` at most; the scene's\n"
"	-- entities to read, move.lua's library to check what it makes:\n"
"	-- c.move_lib, as the clients' kit.move_lib; c:move is another thing)\n"
"	local most = req.max_children or 63\n"
"	c.entities = req.entities or {}\n"
"	if req.handler == 'on_build' then c.move_lib = move end\n"
"	function c:child(t)\n"
"		if type(t) ~= 'table' or type(t.type) ~= 'string' then error('child: {type = name, pos = {x, y, z}, ...}', 2) end\n"
"		if #build.entities >= most then error('child: ' .. most .. ' a build at most', 2) end\n"
"		local pos = t.pos or {0, 0, 0}\n"
"		if type(pos) ~= 'table' then error('child: pos is {x, y, z}', 2) end\n"
"		if t.params ~= nil and type(t.params) ~= 'table' then error('child: params is a table', 2) end\n"
"		local id = #build.entities + 1\n"
"		build.entities[id] = {id = id, parent = tonumber(t.parent) or 0,\n"
"			name = t.name ~= nil and tostring(t.name):sub(1, 64) or nil,\n"
"			pos = {tonumber(pos[1]) or 0, tonumber(pos[2]) or 0, tonumber(pos[3]) or 0},\n"
"			yaw = tonumber(t.yaw), pitch = tonumber(t.pitch), roll = tonumber(t.roll),\n"
"			components = {{type = t.type, params = t.params or {}, links = {}}}}\n"
"		return id\n"
"	end\n"
"	-- (to: a child's number, 0 itself, or {id = n} an entity of c.entities)\n"
"	function c:link(from, output, to, input)\n"
"		local e = build.entities[tonumber(from) or 0]\n"
"		if not e then error('link: from a child, by the number child gave', 2) end\n"
"		local l = e.components[1].links\n"
"		if #l >= 64 then error('link: 64 a child at most', 2) end\n"
"		if type(to) == 'table' then\n"
"			l[#l + 1] = {output = tostring(output), to_entity = tonumber(to.id) or 0, input = tostring(input)}\n"
"		else\n"
"			l[#l + 1] = {output = tostring(output), to = tonumber(to) or 0, input = tostring(input)}\n"
"		end\n"
"	end\n"
"	-- [KIT_GENERATORS] (4z37f) in play: a generator it reaches built again\n"
"	-- live with these parameters over its own (a seed: a new layout), the\n"
"	-- round's alone\n"
"	local gens = {}\n"
"	function c:generate(id, params)\n"
"		if params ~= nil and type(params) ~= 'table' then error('generate: (id, {param = value...})', 2) end\n"
"		if #gens >= 4 then error('generate: 4 a run at most', 2) end\n"
"		gens[#gens + 1] = {tonumber(id) or 0, params or {}}\n"
"	end\n"
"	-- simplified: a voxel's param and tint 0 (a cell is a name)\n"
"	function c:voxel_box(t)\n"
"		if type(t) ~= 'table' or type(t.at) ~= 'table' or type(t.size) ~= 'table' or type(t.cells) ~= 'table' then\n"
"			error('voxel_box: {at = {x, y, z}, size = {x, y, z}, cells = {name...}, air = bool}', 2) end\n"
"		local kinds, index, runs, last = {}, {}, {}, nil\n"
"		for _, name in ipairs(t.cells) do\n"
"			name = tostring(name)\n"
"			local k = index[name]\n"
"			if not k then\n"
"				if #kinds >= 256 then error('voxel_box: 256 voxels at most', 2) end\n"
"				kinds[#kinds + 1] = {name, 0, 0}\n"
"				k = #kinds - 1\n"
"				index[name] = k\n"
"			end\n"
"			if last == k then runs[#runs - 1] = runs[#runs - 1] + 1\n"
"			else runs[#runs + 1] = 1 runs[#runs + 1] = k end\n"
"			last = k\n"
"		end\n"
"		build.voxels = {at = {tonumber(t.at[1]) or 0, tonumber(t.at[2]) or 0, tonumber(t.at[3]) or 0},\n"
"			size = {tonumber(t.size[1]) or 0, tonumber(t.size[2]) or 0, tonumber(t.size[3]) or 0},\n"
"			air = t.air == true, kinds = kinds, runs = runs}\n"
"	end\n"
"	-- What it returned, a boolean and a reason ([KIT] stage 4j: allow)\n"
"	local r1, r2 = h(c, unpack(req.args or {}, 1, req.nargs or 0))\n"
"	inv.finish()\n"
"	if type(r1) == 'boolean' then fx.ret = {r1, type(r2) == 'string' and r2 or ''} end\n"
"	-- [KIT_TOOLS_1] a hit's modifier: the hit as it goes on\n"
"	if req.handler == 'modify_hit' and type(r1) == 'table' then fx.hit = r1 end\n"
"	state_done()\n"
"	-- (once a state of a game's own type)\n"
"	for _, s in ipairs(own and {} or sets) do\n"
"		local t = told[req.type]\n"
"		if not t[tostring(s[1])] and req.type:sub(1, 4) ~= 'kit/' and holes(s[2], 0) then\n"
"			t[tostring(s[1])] = true\n"
"			c:log('state ' .. tostring(s[1]) .. ': its number keys have gaps, so they come back as text (\"3\", not 3): ' ..\n"
"				'write and read it by tostring(n), or fill 1 to n')\n"
"		end\n"
"	end\n"
"	local bs = board and board:save()\n"
"	if own then for k, v in pairs(bs or {}) do sets[#sets + 1] = {k, v} end\n"
"	elseif bs or #acts > 0 then fx.board = {set = bs or {}, acts = acts} end\n"
"	fx.set = sets\n"
"	fx.emit = emits\n"
"	if #spawns > 0 then fx.spawn = spawns end\n"
"	if #removes > 0 then fx.remove = removes end\n"
"	if #sends > 0 then fx.send = sends end\n"
"	if #lines > 0 then fx.log = lines end\n"
"	if #apps > 0 then fx.app = apps end\n"
"	if #sounds > 0 then fx.sounds = sounds end\n"
"	if #sessions > 0 then fx.sessions = sessions end\n"
"	if req.handler == 'on_build' then fx.build = build end\n"
"	if #gens > 0 then fx.generate = gens end\n"
"	return json(fx)\n"
"end\n"
"-- [KIT] stage 4h: the movement library (client_lua/move.lua), and a\n"
"-- body's steps with it\n"
"local function step(req)\n"
"	local def = types[req.type]\n"
"	if not def or type(def.step) ~= 'function' then error('no movement ' .. tostring(req.type), 0) end\n"
"	if not move then error('no movement library', 0) end\n"
"	local w = move.snapshot(req.world or {})\n"
"	local s = req.state or {}\n"
"	move.steps(def, s, req.inputs or {}, req.dt or 1/60, req.sub or 1, w, req.params or {}, box_cap)\n"
"	return json(s)\n"
"end\n"
"-- [KIT_BUILD_SLICED] Builds across calls, by the host's number: a slice\n"
"-- of one, its answer and whether it is still under way\n"
"local builds, co_create, co_resume, co_status = {}, coroutine.create, coroutine.resume, coroutine.status\n"
"local slice = box_slice\n"
"local function build_slice(n, ms)\n"
"	local co = builds[n]\n"
"	if not co then error('no build ' .. tostring(n), 0) end\n"
"	slice(co, tonumber(ms))\n"
"	local ok, r = co_resume(co)\n"
"	if ok and co_status(co) ~= 'dead' then return '', true end\n"
"	builds[n] = nil\n"
"	if not ok then error(r, 0) end\n"
"	return r\n"
"end\n"
"function box_request(s)\n"
"	local op = s:sub(1, 1)\n"
"	if op == 'B' then\n"
"		local n, ms, z = s:match('^B(%d+) (%d+)%z()')\n"
"		if not n then error('a build with no number', 0) end\n"
"		local f = assert(loadstring(s:sub(z), '=request'))\n"
"		setfenv(f, {})\n"
"		local req = f()\n"
"		builds[n] = co_create(function() return run(req) end)\n"
"		return build_slice(n, ms)\n"
"	elseif op == 'Y' then\n"
"		local n, ms = s:match('^Y(%d+) (%d+)$')\n"
"		return build_slice(n, ms)\n"
"	elseif op == 'X' then\n"
"		builds[s:sub(2)] = nil\n"
"		return 'true'\n"
"	elseif op == 'L' then\n"
"		local f = assert(loadstring(s:sub(2), '=move'))\n"
"		setfenv(f, {math = math_lib, ipairs = ipairs, pairs = pairs, type = type,\n"
"			tostring = tostring, tonumber = tonumber, setmetatable = setmetatable})\n"
"		move = f()\n"
"		return 'true'\n"
"	elseif op == 'P' then\n"
"		local f = assert(loadstring(s:sub(2), '=board'))\n"
"		setfenv(f, {math = math_lib, ipairs = ipairs, pairs = pairs, type = type, error = error,\n"
"			tostring = tostring, tonumber = tonumber, setmetatable = setmetatable, table = table, string = string})\n"
"		board_lib = f()\n"
"		return 'true'\n"
"	elseif op == 'N' then\n"
"		box_seed(tonumber(s:sub(2)) or 0)\n"
"		return 'true'\n"
"	elseif op == 'S' then\n"
"		local f = assert(loadstring(s:sub(2), '=request'))\n"
"		setfenv(f, {})\n"
"		return step(f())\n"
"	elseif op == 'D' then\n"
"		local z = s:find('\\0', 2, true)\n"
"		if not z then error('a define with no name', 0) end\n"
"		return define(s:sub(2, z - 1), s:sub(z + 1))\n"
"	elseif op == 'C' then\n"
"		-- [KIT_CUSTOM_TYPES] a client part's syntax: compiled, never run\n"
"		local z = s:find('\\0', 2, true)\n"
"		if not z then error('a check with no name', 0) end\n"
"		local name = s:sub(2, z - 1)\n"
"		if s:byte(z + 1) == 27 then error(name .. ': a precompiled chunk is refused', 0) end\n"
"		assert(loadstring(s:sub(z + 1), '=' .. name))\n"
"		return 'true'\n"
"	elseif op == 'R' then\n"
"		local f = assert(loadstring(s:sub(2), '=request'))\n"
"		setfenv(f, {})\n"
"		return run(f())\n"
"	elseif op == 'M' then\n"
"		-- [KIT] stage 5: an older version's parameters as the type's\n"
"		-- migrate(params, from) makes them\n"
"		local f = assert(loadstring(s:sub(2), '=request'))\n"
"		setfenv(f, {})\n"
"		local req = f()\n"
"		local def = types[req.type]\n"
"		if not def or type(def.migrate) ~= 'function' then error('no migrate in ' .. tostring(req.type), 0) end\n"
"		local p = def.migrate(req.params or {}, req.from)\n"
"		if type(p) ~= 'table' then error('migrate returns no table', 0) end\n"
"		return json(p)\n"
"	end\n"
"	error('an unknown request', 0)\n"
"end\n";

static void *l_alloc(void *ud, void *ptr, size_t osize, size_t nsize)
{
	(void)ud;
	(void)osize;
	if(nsize == 0){
		free(ptr);
		return NULL;
	}
	return realloc(ptr, nsize);
}

/* In the protected call: the state's first making, then the request */
static int f_request(lua_State *l)
{
	const char *in = (const char*)lua_touserdata(l, 1);
	const size_t n = *(const size_t*)lua_touserdata(l, 2);
	lua_getglobal(l, "box_request");
	lua_pushlstring(l, in, n);
	/* its answer, and [KIT_BUILD_SLICED] whether a build is under way */
	lua_call(l, 1, 2);
	return 2;
}

static int f_open(lua_State *l)
{
	lua_pushcfunction(l, luaopen_base);
	lua_call(l, 0, 0);
	lua_pushcfunction(l, luaopen_string);
	lua_call(l, 0, 0);
	lua_pushcfunction(l, luaopen_table);
	lua_call(l, 0, 0);
	lua_pushcfunction(l, l_log);
	lua_setglobal(l, "box_log");
	lua_pushcfunction(l, l_mark);
	lua_setglobal(l, "box_mark");
	lua_pushcfunction(l, l_seed);
	lua_setglobal(l, "box_seed");
	lua_pushcfunction(l, l_cap);
	lua_setglobal(l, "box_cap");
	lua_pushcfunction(l, l_slice);
	lua_setglobal(l, "box_slice");
	lua_pushcfunction(l, l_voxels);
	lua_setglobal(l, "box_voxels");
	lua_pushcfunction(l, l_dice);
	lua_setglobal(l, "box_dice");
	lua_newtable(l);
	luaL_register(l, NULL, MATH);
	lua_setglobal(l, "box_math");
	if(luaL_loadbuffer(l, PRELUDE, sizeof(PRELUDE) - 1, "=kit") != 0)
		lua_error(l);
	lua_call(l, 0, 0);
	return 0;
}

/* The protected call's entry, what box_recover() puts back */
static void enter(void)
{
	g_entry.top = savestack(L, L->top);
	g_entry.ci = saveci(L, L->ci);
	g_entry.errfunc = L->errfunc;
	g_entry.nCcalls = L->nCcalls;
	g_entry.allowhook = L->allowhook;
	g_pending = 0;
	g_thrower = NULL;
}

__attribute__((noinline)) static int call_inner(void)
{
	if(!L){
		L = lua_newstate(l_alloc, NULL);
		if(!L){
			out('E', "out of memory", 13);
			return 1;
		}
		enter();
		if(lua_cpcall(L, f_open, NULL) != 0){
			out('E', "the prelude failed", 18);
			return 1;
		}
	}
	const int n = buildat_call_input(NULL, 0);
	if(n < 0){
		out('E', "no input", 8);
		return 1;
	}
	char *in = (char*)malloc((size_t)n + 1);
	if(!in){
		out('E', "out of memory", 13);
		return 1;
	}
	buildat_call_input(in, (unsigned)n);
	size_t len = (size_t)n;
	lua_settop(L, 0);
	lua_pushcfunction(L, f_request);
	lua_pushlightuserdata(L, in);
	lua_pushlightuserdata(L, &len);
	enter();
	g_entry.top = savestack(L, L->top - 3);
	/* simplified: the input buffer leaks when the call traps (its pointer
	** was in the lost frame); a request is small */
	const int status = lua_pcall(L, 2, 2, 0);
	free(in);
	size_t rn = 0;
	const char *r = lua_tolstring(L, status != 0 ? -1 : -2, &rn);
	if(status != 0 || !r)
		out('E', r ? r : "?", r ? rn : 1);
	else
		out(lua_toboolean(L, -1) ? 'Y' : 'O', r, rn);
	lua_settop(L, 0);
	return status != 0;
}

/* After a trap: 1 and "E" with the message when it was a Lua error, the
** state unwound to box_call's protected call; 0 when it was not */
__attribute__((noinline)) static int recover_inner(void)
{
	if(!L || !g_pending)
		return 0;
	const int status = g_pending;
	lua_State *from = g_thrower;
	g_pending = 0;
	g_thrower = NULL;
	L->errorJmp = NULL;
	StkId oldtop = restorestack(L, g_entry.top);
	luaF_close(L, oldtop);
	/* [KIT_BUILD_SLICED] thrown in a build's coroutine: its message here,
	** the coroutine dead (never resumed: "cannot resume dead") */
	if(from && from != L){
		setobj2s(L, oldtop, from->top - 1);
		L->top = oldtop + 1;
		from->status = (lu_byte)status;
		lua_sethook(from, NULL, 0, 0);
	}
	luaD_seterrorobj(L, status, oldtop);
	L->nCcalls = g_entry.nCcalls;
	L->ci = restoreci(L, g_entry.ci);
	L->base = L->ci->base;
	L->savedpc = L->ci->savedpc;
	L->allowhook = g_entry.allowhook;
	if(L->size_ci > LUAI_MAXCALLS){
		const int inuse = (int)(L->ci - L->base_ci);
		if(inuse + 1 < LUAI_MAXCALLS)
			luaD_reallocCI(L, LUAI_MAXCALLS);
	}
	L->errfunc = g_entry.errfunc;
	/* (a step's cap off: the error came inside the step) */
	lua_sethook(L, NULL, 0, 0);
	size_t rn = 0;
	const char *r = lua_tolstring(L, -1, &rn);
	out('E', r ? r : "?", r ? rn : 1);
	lua_settop(L, 0);
	return 1;
}

/* The exports keep no frame of their own: the stack pointer a trap left
** deep is put back to the top here, before anything uses it */
BUILDAT_SERVER_EXPORT int box_call(void)
{
	if(!g_stack_top)
		g_stack_top = get_sp();
	else
		set_sp(g_stack_top);
	return call_inner();
}

BUILDAT_SERVER_EXPORT int box_recover(void)
{
	if(!g_stack_top)
		return 0;
	set_sp(g_stack_top);
	return recover_inner();
}
