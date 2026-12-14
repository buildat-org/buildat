// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2014 Perttu Ahola <celeron55@gmail.com>
#include "lua_bindings/init.h"
#include "lua_bindings/util.h"
#include "core/log.h"
#include "client/app.h"
#include "client/config.h"
#include "interface/fs.h"
#include "lua_bindings/tree_depth.h"
#include <tolua++.h>
#include <cstring>
#include <vector>
#include <Context.h>
#include <Scene.h>
#include <Sound.h>
#include <Image.h>
#include <MemoryBuffer.h>
#include <VectorBuffer.h>
#include <Profiler.h>
#include <ResourceCache.h>
#include <Camera.h>
#include <Graphics.h>
#include <Node.h>
#include <Renderer.h>
#include <RenderSurface.h>
#include <Texture2D.h>
#include <UIElement.h>
#include <Text.h>
#include <DropDownList.h>
#include <Font.h>
#include <Viewport.h>
#define MODULE "lua_bindings"

namespace magic = Urho3D;

extern client::Config g_client_config;

// Just do this; Urho3D's stuff doesn't really clash with anything in buildat
using namespace Urho3D;

namespace lua_bindings {

#define GET_TOLUA_STUFF(result_name, index, type) \
	if(!tolua_isusertype(L, index, #type, 0, &tolua_err)){ \
		tolua_error(L, __PRETTY_FUNCTION__, &tolua_err); \
		return 0; \
	} \
	type *result_name = (type*)tolua_tousertype(L, index, 0);
#define TRY_GET_TOLUA_STUFF(result_name, index, type) \
	type *result_name = nullptr; \
	if(tolua_isusertype(L, index, #type, 0, &tolua_err)){ \
		result_name = (type*)tolua_tousertype(L, index, 0); \
	}

static int l_profiler_block_begin(lua_State *L)
{
	// A name, which Urho3D's profiler reads without asking whether there
	// is one; a server's Lua passing none crashed the next profiler_data
	const char *name = luaL_checkstring(L, 1);

	lua_getfield(L, LUA_REGISTRYINDEX, "__buildat_app");
	app::App *buildat_app = (app::App*)lua_touserdata(L, -1);
	lua_pop(L, 1);
	Context *context = buildat_app->get_scene()->GetContext();

	Profiler *profiler = context->GetSubsystem<magic::Profiler>();
	if(!profiler)
		return 0;
	// And 64 deep at most: each frame walks the blocks recursively, so a
	// script's million unended begins would have been the stack's end
	int depth = 0;
	for(const ProfilerBlock *b = profiler->GetCurrentBlock(); b; b = b->parent_)
		if(++depth > 64)
			return luaL_error(L, "profiler_block_begin: 64 blocks deep at most");
	profiler->BeginBlock(name);

	return 0;
}

// profiler_data(max_depth) -> string: Urho3D's profiler table for the
// interval since the last call (a block's average and max per frame), which
// is what says where a frame went when the script's own marks do not
// ([FRAME_PEAK]). Each call starts the next interval.
static int l_profiler_data(lua_State *L)
{
	int max_depth = luaL_optinteger(L, 1, 3);

	lua_getfield(L, LUA_REGISTRYINDEX, "__buildat_app");
	app::App *buildat_app = (app::App*)lua_touserdata(L, -1);
	lua_pop(L, 1);
	Context *context = buildat_app->get_scene()->GetContext();

	Profiler *profiler = context->GetSubsystem<magic::Profiler>();
	if(!profiler)
		return 0;
	magic::String data = profiler->PrintData(false, false, max_depth);
	profiler->BeginInterval();
	lua_pushstring(L, data.CString());
	return 1;
}

static int l_profiler_block_end(lua_State *L)
{
	lua_getfield(L, LUA_REGISTRYINDEX, "__buildat_app");
	app::App *buildat_app = (app::App*)lua_touserdata(L, -1);
	lua_pop(L, 1);
	Context *context = buildat_app->get_scene()->GetContext();

	Profiler *profiler = context->GetSubsystem<magic::Profiler>();
	if(profiler)
		profiler->EndBlock();

	return 0;
}

// add_resource_dir(path: string) -> bool
//
// Puts a directory on Urho3D's resource search path, so that files written
// there can be asked for by name. Urho3D's own Lua bindings do not expose
// this, and the Luanti client extension needs it for the media a server sends.
//
// Only directories under the client's cache path are allowed. A resource dir
// is readable by everything the client draws, including sandboxed game code,
// so this is not a general "put any directory on the search path" call.
static int l_add_resource_dir(lua_State *L)
{
	ss_ path = interface::fs::get_absolute_path(lua_checkcppstring(L, 1));
	if(!interface::fs::is_inside_path(path,
			g_client_config.get<ss_>("cache_path")))
		return luaL_error(L, "add_resource_dir(): \"%s\" is not under the "
				"cache path", path.c_str());
	if(!interface::fs::path_exists(path))
		return luaL_error(L, "add_resource_dir(): \"%s\" does not exist",
				path.c_str());

	lua_getfield(L, LUA_REGISTRYINDEX, "__buildat_app");
	app::App *buildat_app = (app::App*)lua_touserdata(L, -1);
	lua_pop(L, 1);
	Context *context = buildat_app->get_scene()->GetContext();

	ResourceCache *rc = context->GetSubsystem<magic::ResourceCache>();
	bool ok = rc->AddResourceDir(path.c_str());
	if(ok)
		log_v(MODULE, "add_resource_dir(): \"%s\"", cs(path));
	else
		log_w(MODULE, "add_resource_dir(): \"%s\" failed", cs(path));
	lua_pushboolean(L, ok);
	return 1;
}

// render_scene_to_texture(scene: Scene, camera_node: Node, w, h) -> Texture2D
//
// A scene drawn into a texture instead of into the window. What wants it is a
// thumbnail: a model or a voxel volume seen on its own, on a button.
//
// One function rather than RenderSurface, its update modes and the texture
// formats, because a thumbnail is all anyone has needed; exposing the surface
// properly is what a live mirror or a portal would want.
//
// simplified: the surface updates every frame for as long as the texture
// lives, and neither is ever freed. A thumbnail's scene is a few thousand
// voxels at 96x96, so this is cheap, and it is what makes a texture correct
// after geometry that was built asynchronously arrives. The upgrade path is
// a manual update mode and a call to queue one.
static int l_render_scene_to_texture(lua_State *L)
{
	tolua_Error tolua_err;
	GET_TOLUA_STUFF(scene, 1, Scene);
	GET_TOLUA_STUFF(camera_node, 2, Node);
	int w = lua_tointeger(L, 3);
	int h = lua_tointeger(L, 4);
	if(w <= 0 || h <= 0 || w > 4096 || h > 4096)
		return luaL_error(L, "render_scene_to_texture(): %ix%i is not a "
				"sensible size", w, h);
	Camera *camera = camera_node->GetComponent<Camera>();
	if(camera == nullptr)
		return luaL_error(L, "render_scene_to_texture(): the node has no "
				"Camera component");

	Context *context = scene->GetContext();
	SharedPtr<Texture2D> texture(new Texture2D(context));
	texture->SetSize(w, h, Graphics::GetRGBFormat(), TEXTURE_RENDERTARGET);
	texture->SetFilterMode(FILTER_BILINEAR);
	RenderSurface *surface = texture->GetRenderSurface();
	if(surface == nullptr)
		return luaL_error(L, "render_scene_to_texture(): the texture has no "
				"render surface");
	surface->SetViewport(0, new Viewport(context, scene, camera));
	surface->SetUpdateMode(SURFACE_UPDATEALWAYS);

	// Held by a reference that is never released, because what goes to Lua is
	// a raw pointer and nothing else holds one. Deliberately leaked rather
	// than kept in a container: a container of SharedPtr destroyed at exit
	// tears a viewport down after Urho3D's context is gone, which is a crash
	// on the way out.
	texture->AddRef();

	tolua_pushusertype(L, (void*)texture.Get(), "Texture2D");
	return 1;
}

// set_preferred_viewports({viewport, ...}). An empty table is teardown.
// The engine draws these at the user's render_scale; see
// CApp::apply_preferred_viewports() in src/client/app.cpp.
static int l_set_preferred_viewports(lua_State *L)
{
	tolua_Error tolua_err;
	if(!lua_istable(L, 1))
		return luaL_error(L, "set_preferred_viewports(): expected a table");

	sv_<Viewport*> viewports;
	size_t n = lua_objlen(L, 1);
	for(size_t i = 1; i <= n; i++){
		lua_rawgeti(L, 1, i);
		GET_TOLUA_STUFF(viewport, -1, Viewport);
		lua_pop(L, 1);
		viewports.push_back(viewport);
	}

	lua_getfield(L, LUA_REGISTRYINDEX, "__buildat_app");
	app::App *buildat_app = (app::App*)lua_touserdata(L, -1);
	lua_pop(L, 1);
	buildat_app->set_preferred_viewports(viewports);
	return 0;
}

// set_voxel_data(node, data: string)
// A chunk node's buildat_voxel_data from a string, which is what a volume
// serializes to; the mesher reads the var and a string has no way into a
// Variant from the sandbox. For a client's predicted dig or place
// ([PREDICTION]); the server's replication of the var overwrites it.
static int l_set_voxel_data(lua_State *L)
{
	tolua_Error tolua_err;
	GET_TOLUA_STUFF(node, 1, Node);
	size_t len = 0;
	const char *data = lua_tolstring(L, 2, &len);
	if(!data)
		throw Exception("set_voxel_data: data must be a string");
	node->SetVar(StringHash("buildat_voxel_data"), Variant(
			PODVector<uint8_t>((const uint8_t*)data, len)));
	return 0;
}

// image_set_data(image, w, h, components, data: string)
// **A generated tile in one call** ([ROOM_BOOT], 2026-09-24): the room
// draws seventy marks at boot and each was four thousand wrapped
// SetPixel calls -- a quarter of a million crossings of the sandbox for
// pictures that are built in Lua and never read back. Image::SetData
// takes the whole buffer, and a Lua string is already one; it is not in
// Urho3D's own .pkg, so it is bound here rather than regenerated there.
// components is 1 to 4: luminance, luminance and alpha, rgb, rgba.
static int l_image_set_data(lua_State *L)
{
	tolua_Error tolua_err;
	GET_TOLUA_STUFF(image, 1, Image);
	int w = lua_tointeger(L, 2);
	int h = lua_tointeger(L, 3);
	int comps = lua_tointeger(L, 4);
	size_t len = 0;
	const char *data = lua_tolstring(L, 5, &len);
	if(!data)
		throw Exception("image_set_data: data must be a string");
	if(w < 1 || h < 1 || comps < 1 || comps > 4)
		throw Exception("image_set_data: w, h >= 1 and components 1..4");
	if(len != (size_t)w * (size_t)h * (size_t)comps)
		throw Exception("image_set_data: the string is not w * h * "
				"components bytes");
	if(!image->SetSize(w, h, comps))
		throw Exception("image_set_data: SetSize failed");
	image->SetData((const unsigned char*)data);
	return 0;
}

// image_set_region(image, x, y, w, h, data: string[, flip_y])
// **A rectangle of an image the script made** ([HEIGHTMAP_REST]): the
// bytes are w * h of the image's components each, row by row, written at
// (x, y) -- from the bottom row up with flip_y, as a heightmap's rows are
// the image's turned over. builtin/heightmap writes an edit's rectangle
// with it instead of building a 1025x1025 image again in Lua.
static int l_image_set_region(lua_State *L)
{
	tolua_Error tolua_err;
	GET_TOLUA_STUFF(image, 1, Image);
	const int x = lua_tointeger(L, 2), y = lua_tointeger(L, 3);
	const int w = lua_tointeger(L, 4), h = lua_tointeger(L, 5);
	size_t len = 0;
	const char *data = lua_tolstring(L, 6, &len);
	const bool flip = lua_toboolean(L, 7);
	if(!data)
		throw Exception("image_set_region: data must be a string");
	if(image->IsCompressed() || image->GetDepth() != 1 || !image->GetData())
		throw Exception("image_set_region: not a plain 2D image");
	const int comps = image->GetComponents();
	if(w < 1 || h < 1 || x < 0 || y < 0 || x + w > image->GetWidth() ||
			y + h > image->GetHeight())
		throw Exception("image_set_region: the rectangle is not inside the"
				" image");
	if(len != (size_t)w * h * comps)
		throw Exception("image_set_region: the string is not w * h * "
				"components bytes");
	unsigned char *d = image->GetData();
	const size_t row = (size_t)image->GetWidth() * comps;
	for(int r = 0; r < h; r++){
		const int dy = flip ? y + h - 1 - r : y + r;
		memcpy(d + dy * row + (size_t)x * comps, data + (size_t)r * w * comps,
				(size_t)w * comps);
	}
	return 0;
}

// texture_set_region(texture, image, x, y, w, h)
// [HEIGHTMAP_REST] A rectangle of an image into a texture of its size, and
// the texture's smaller levels made again: what changed of a weight map
// goes to the GPU, not the whole of it. Four components (RGBA), the format
// Texture2D:SetData(image) made from a 4-component image.
// A device reset loses what was written this way (Urho3D keeps no copy):
// the caller keeps the image and gives it whole again on ScreenMode.
static int l_texture_set_region(lua_State *L)
{
	tolua_Error tolua_err;
	GET_TOLUA_STUFF(texture, 1, Texture2D);
	GET_TOLUA_STUFF(image, 2, Image);
	const int x = lua_tointeger(L, 3), y = lua_tointeger(L, 4);
	const int w = lua_tointeger(L, 5), h = lua_tointeger(L, 6);
	if(image->IsCompressed() || image->GetDepth() != 1 || !image->GetData() ||
			image->GetComponents() != 4 || texture->GetComponents() != 4)
		throw Exception("texture_set_region: an RGBA image and texture");
	if(image->GetWidth() != texture->GetWidth() ||
			image->GetHeight() != texture->GetHeight())
		throw Exception("texture_set_region: the image is not the texture's"
				" size");
	if(w < 1 || h < 1 || x < 0 || y < 0 || x + w > image->GetWidth() ||
			y + h > image->GetHeight())
		throw Exception("texture_set_region: the rectangle is not inside"
				" the image");
	std::vector<unsigned char> buf((size_t)w * h * 4);
	const size_t row = (size_t)image->GetWidth() * 4;
	for(int r = 0; r < h; r++)
		memcpy(&buf[(size_t)r * w * 4], image->GetData() + (y + r) * row +
				(size_t)x * 4, (size_t)w * 4);
	if(!texture->SetData(0, x, y, w, h, buf.data()))
		throw Exception("texture_set_region: SetData failed");
	// glGenerateMipmap works on the bound texture, and SetData unbinds it
	Graphics *graphics = texture->GetSubsystem<Graphics>();
	if(texture->GetLevels() > 1 && graphics){
		graphics->SetTextureForUpdate(texture);
		texture->RegenerateLevels();
		graphics->SetTexture(0, nullptr);
	}
	return 0;
}

// sound_set_data(sound, data: string)
// [DOOM_APP] A Sound's samples from a string: safe_classes.lua's
// Sound:SetData(string), which checks the sizes first. A string is how a
// module's wasm hands bytes over; the VectorBuffer it took before was one
// binding call per sample.
static int l_sound_set_data(lua_State *L)
{
	tolua_Error tolua_err;
	GET_TOLUA_STUFF(sound, 1, Sound);
	size_t len = 0;
	const char *data = lua_tolstring(L, 2, &len);
	if(!data || len == 0)
		throw Exception("sound_set_data: data must be a string, not empty");
	sound->SetData(data, (unsigned)len);
	return 0;
}

// image_load_data(image, data: string[, max_side]) -> whether it was read
// **A PNG or a JPEG from its bytes** ([HEARTH_ATTACHMENTS]): a picture a
// server sends at run time, as Hearth's thumbnails, not a resource of the
// cache. max_side is 1024 unless said, 4096 at most, and the file is at
// most max_side squared bytes (1 MiB at 1024). A PNG says its size in its
// header and is refused from that before the decode; a JPEG is checked
// once read, the decoder's 8192 a side the cap on what it may unpack to.
// The 4096 is for vanilla's loading picture ([LOADING_PIC_DECODE]), a
// 2 MB 1920x1080 PNG.
static int l_image_load_data(lua_State *L)
{
	tolua_Error tolua_err;
	GET_TOLUA_STUFF(image, 1, Image);
	size_t len = 0;
	const char *data = lua_tolstring(L, 2, &len);
	if(!data)
		throw Exception("image_load_data: data must be a string");
	lua_Integer max_side = luaL_optinteger(L, 3, 1024);
	if(max_side < 1 || max_side > 4096)
		throw Exception("image_load_data: max_side is 1 to 4096");
	const unsigned char *u = (const unsigned char*)data;
	auto be32 = [&](size_t i){
		return (uint32_t)u[i] << 24 | (uint32_t)u[i+1] << 16 |
				(uint32_t)u[i+2] << 8 | (uint32_t)u[i+3];
	};
	// IHDR first, where its size is read below: an Apple CgBI chunk before
	// it (stb_image takes those) put the size past the check, and an 8192
	// a side picture was decoded before it was refused ([SEC_RUN5_LEFTOVERS])
	bool png = len >= 24 && memcmp(data, "\x89PNG", 4) == 0 &&
			memcmp(data + 12, "IHDR", 4) == 0;
	bool ok = len <= (size_t)(max_side * max_side) && (png ||
			(len >= 4 && memcmp(data, "\xff\xd8\xff", 3) == 0));
	// IHDR's width and height, bytes 16 to 23
	if(ok && png)
		ok = be32(16) <= (uint32_t)max_side && be32(20) <= (uint32_t)max_side;
	if(ok){
		MemoryBuffer buf(data, (unsigned)len);
		ok = image->Load(buf) && image->GetWidth() <= max_side &&
				image->GetHeight() <= max_side;
	}
	lua_pushboolean(L, ok);
	return 1;
}

// texture_png(texture) -> a PNG's bytes (RGB), or nil and why not
// [KIT_AGENT_VISUALS] **A render target's pixels as a PNG**: what Kit's
// get_view sends an agent, its client having drawn an off-screen camera
// into a texture of its own (builtin/kit/client_lua/module.lua). A render
// target of RGBA or RGB only, 8192 a side at most (the floor planner's
// exported plan, [FP_EXPORT_PICTURE]): what its caller drew
// into it with its own scene and camera, never the window (whose UI shows
// what a server must not read: another's windows, the user's typing) and
// never a texture of the cache. The read waits for the GPU.
static int l_texture_png(lua_State *L)
{
	tolua_Error tolua_err;
	GET_TOLUA_STUFF(texture, 1, Texture2D);
	auto refuse = [&](const char *why){
		lua_pushnil(L);
		lua_pushstring(L, why);
		return 2;
	};
	const int w = texture->GetWidth(), h = texture->GetHeight();
	const unsigned fmt = texture->GetFormat();
	if(texture->GetUsage() != TEXTURE_RENDERTARGET || w < 1 || h < 1 ||
			w > 8192 || h > 8192 || (fmt != Graphics::GetRGBAFormat() &&
			fmt != Graphics::GetRGBFormat()))
		return refuse("an RGBA or RGB render target 8192 a side at most");
	const unsigned c = fmt == Graphics::GetRGBAFormat() ? 4 : 3;
	// RGB: a render target's alpha is whatever the passes left in it.
	// The pixels freed before the PNG is made: at 8192 a side they are
	// 256 MB, and a web client's heap is 2 GB at most
	Image img(texture->GetContext());
	img.SetSize(w, h, 3);
	{
		std::vector<unsigned char> px((size_t)w * h * c);
		if(!texture->GetData(0, px.data()))
			return refuse("the texture could not be read");
		unsigned char *out = img.GetData();
		for(size_t i = 0, n = (size_t)w * h; i < n; i++)
			memcpy(out + i * 3, px.data() + i * c, 3);
	}
	VectorBuffer buf;
	if(!img.Save(buf))
		return refuse("the PNG could not be made");
	lua_pushlstring(L, (const char*)buf.GetData(), buf.GetSize());
	return 1;
}

// get_voxel_data(node) -> string, or nil for a node without the var
static int l_get_voxel_data(lua_State *L)
{
	tolua_Error tolua_err;
	GET_TOLUA_STUFF(node, 1, Node);
	const Variant &var = node->GetVar(StringHash("buildat_voxel_data"));
	if(var.GetType() != VAR_BUFFER){
		lua_pushnil(L);
		return 1;
	}
	const PODVector<uint8_t> &buf = var.GetBuffer();
	lua_pushlstring(L, buf.Size() ? (const char*)&buf[0] : "", buf.Size());
	return 1;
}

// hold_ref(unsafe) -> a userdata holding a reference to the object, or
// nil for what is not reference counted. **A wrapper keeps its object**
// ([SECURITY_RUN_1]): tolua's userdata is a bare pointer, so an object
// the engine let go of -- a cloned RenderPath with its viewport -- was
// freed under a script's wrapper, and a call through it used it (the
// game fuzz). extension/magic_sandbox holds one of these per object
// wrapped, for as long as a wrapper of it lives.
// Reference counted by tolua's account (its RefCounted), or one of the
// classes it registers without a base though Urho's are reference
// counted. Subsystems are left out: they live as long as the client, and
// a reference held into Lua's close would outlive the Context.
static const char *const HELD_ROOTS[] = {"RefCounted", "Resource",
		"RenderPath", "Viewport", "RenderSurface", "SoundStream"};
// **Released at the frame's start, not in the collector**
// ([HOLD_REF_UAF]): a collection runs at any allocation, and a release
// there that deletes a Scene detaches its whole tree, freeing every node
// only its parent held -- one a binding had just made and not yet handed
// to hold_ref (a script whose scene was collected under its nodes, 4000
// CreateChild in). Nothing is deleted under Lua that way; the client
// calls release_held_refs() at each frame's start, and from its own end
// on the releases are made at once again (the Lua state's close). Never
// destroyed: what an exit by another way left in it is not released after
// the Context.
static std::vector<SharedPtr<RefCounted>> &g_released =
		*new std::vector<SharedPtr<RefCounted>>;
static bool g_release_at_once = false;
static int l_held_ref_gc(lua_State *L)
{
	SharedPtr<RefCounted> *p = (SharedPtr<RefCounted>*)lua_touserdata(L, 1);
	if(!g_release_at_once && *p)
		g_released.push_back(*p);
	p->~SharedPtr();
	return 0;
}
void release_held_refs(bool from_now_at_once)
{
	// Swapped out first: a release that runs Lua can queue more
	std::vector<SharedPtr<RefCounted>> v;
	v.swap(g_released);
	v.clear();
	if(from_now_at_once){
		g_release_at_once = true;
		g_released.clear();
	}
}
static int l_hold_ref(lua_State *L)
{
	tolua_Error err;
	bool held = false;
	for(const char *root : HELD_ROOTS)
		if(tolua_isusertype(L, 1, root, 0, &err))
			held = true;
	for(const char *sub : {"Graphics", "Input", "UI", "Time", "Audio"})
		if(tolua_isusertype(L, 1, sub, 0, &err))
			held = false;
	// simplified: the pointer is cast as tolua casts it, which holds while
	// RefCounted is at the start of every class (Urho's single bases)
	RefCounted *p = held ? (RefCounted*)tolua_tousertype(L, 1, 0) : nullptr;
	if(!p)
		return 0;
	// One a script made (Node(), Scene()) is tolua's to delete when its
	// userdata is collected, whatever else holds it -- the engine, or the
	// reference below: the count decides from here
	void *u = *(void**)lua_touserdata(L, 1);
	lua_getfield(L, LUA_REGISTRYINDEX, "tolua_gc");
	if(lua_istable(L, -1)){
		lua_pushlightuserdata(L, u);
		lua_pushnil(L);
		lua_rawset(L, -3);
	}
	lua_pop(L, 1);
	new(lua_newuserdata(L, sizeof(SharedPtr<RefCounted>)))
			SharedPtr<RefCounted>(p);
	if(luaL_newmetatable(L, "buildat_held_ref")){
		lua_pushcfunction(L, l_held_ref_gc);
		lua_setfield(L, -2, "__gc");
	}
	lua_setmetatable(L, -2);
	return 1;
}

// tree_depth(node_or_element, limit) -> how many levels it is below its
// root, counted up to limit + 1 ([SANDBOX_TREE_DEPTH]), as the sandbox's
// CreateChild asks of each parent: in Lua it was a tolua call a level, and
// chains of a thousand took seconds.
static int l_tree_depth(lua_State *L)
{
	tolua_Error tolua_err;
	int limit = luaL_checkinteger(L, 2);
	TRY_GET_TOLUA_STUFF(node, 1, Node);
	if(node){
		lua_pushinteger(L, tree_depth(node, limit));
	} else {
		GET_TOLUA_STUFF(element, 1, UIElement);
		lua_pushinteger(L, tree_depth(element, limit));
	}
	return 1;
}

// tree_height(element, limit) -> how many levels there are under a UI
// element, counted up to limit + 1 ([SANDBOX_TREE_DEPTH])
static int l_tree_height(lua_State *L)
{
	tolua_Error tolua_err;
	int limit = luaL_checkinteger(L, 2);
	GET_TOLUA_STUFF(element, 1, UIElement);
	lua_pushinteger(L, tree_height(element, limit));
	return 1;
}

// [KIT_EDITOR_FONT] An element and all under it drawn at a share of its
// text size: each Text's font, and every other element's min, max and
// current size (what code or a style set) and its layout's spacing and
// border; a dropdown's popup with it. Children first: a layout grows to
// its children but never shrinks by itself. Each element keeps the share
// it was given in a var, so a call each frame scales only what is new or
// what the share changed for.
// simplified: a share changed again is a ratio of the rounded sizes, so a
// size can drift by a pixel; a size code sets again on a scaled element
// stays as it set it
static const StringHash UI_SCALE_VAR("buildat_text_scale");
static void ui_text_scale(UIElement *e, float f, int limit)
{
	if(limit < 0)
		return;
	// Its size before its children's: a layout grown to them scaled again
	// is a share too big, the excess handed to its flexible children (rows
	// at 130 % twice a button tall, [FP_FONT_ROWS_STRETCH]); and whether
	// it was as small as they let it (a column, a row: laid out at theirs)
	const IntVector2 sz = e->GetSize(), tight = e->GetEffectiveMinSize();
	// A copy: a font change may lay the children out again
	const Vector<SharedPtr<UIElement>> children = e->GetChildren();
	for(const SharedPtr<UIElement> &c : children)
		ui_text_scale(c.Get(), f, limit - 1);
	if(DropDownList *d = dynamic_cast<DropDownList*>(e))
		if(d->GetPopup() && d->GetPopup()->GetParent() != e)
			ui_text_scale(d->GetPopup(), f, limit - 1);
	const Variant &had = e->GetVar(UI_SCALE_VAR);
	const float r = f / (had.IsEmpty() ? 1.0f : had.GetFloat());
	if(r > 0.999f && r < 1.001f)
		return;
	e->SetVar(UI_SCALE_VAR, f);
	auto s = [&](int v){
		return v >= M_MAX_INT || v <= 0 ? v : std::max(1, (int)lroundf(v * r));
	};
	if(Text *t = dynamic_cast<Text*>(e)){
		const bool fw = t->IsFixedWidth();
		const int w = t->GetWidth(), h = t->GetHeight();
		if(t->GetFont())
			t->SetFont(t->GetFont(), t->GetFontSize() * r);
		// A width or a height code fixed (a dropdown's label, its rows) as
		// the text; a Text's height is always fixed, its own rows' or not
		if(fw)
			t->SetFixedWidth(s(w));
		t->SetFixedHeight(s(h));
		return;
	}
	const IntVector2 mn = e->GetMinSize(), mx = e->GetMaxSize();
	e->SetMinSize(s(mn.x_), s(mn.y_));
	e->SetMaxSize(s(mx.x_), s(mx.y_));
	if(e->GetLayoutMode() != LM_FREE){
		const IntRect b = e->GetLayoutBorder();
		e->SetLayoutSpacing(s(e->GetLayoutSpacing()));
		e->SetLayoutBorder(IntRect(s(b.left_), s(b.top_),
				s(b.right_), s(b.bottom_)));
	}
	// Down to what its min and its children allow; one at its children's
	// size to theirs as scaled, not its own scaled: that is a few pixels
	// more than theirs rounded and spaced, handed to its flexible rows.
	// simplified: above 1 only; below it as before (a row a few pixels
	// taller in a long column), kept as the default 80 % was measured at.
	// r is the ratio to the share it had, not the share: one rescaled 0.8
	// -> 0.9 takes this way too. Both editors make their panels again on
	// a font change, so a share changed on a scaled element (the drift
	// above) is not reached there
	const bool layout = r > 1 && e->GetLayoutMode() != LM_FREE;
	e->SetSize(layout && sz.x_ <= tight.x_ ? 0 : s(sz.x_),
			layout && sz.y_ <= tight.y_ ? 0 : s(sz.y_));
}

// ui_text_scale(element, share)
static int l_ui_text_scale(lua_State *L)
{
	tolua_Error tolua_err;
	GET_TOLUA_STUFF(element, 1, UIElement);
	const float f = (float)luaL_checknumber(L, 2);
	if(!(f >= 0.25f && f <= 4.0f))
		return luaL_error(L, "ui_text_scale: a share 0.25 to 4");
	ui_text_scale(element, f, MAX_TREE_DEPTH);
	return 0;
}

void init_misc_urho3d(lua_State *L)
{
#define DEF_BUILDAT_FUNC(name){ \
		lua_pushcfunction(L, guarded<l_##name>); \
		lua_setglobal(L, "__buildat_" #name); \
}
	DEF_BUILDAT_FUNC(profiler_block_begin);
	DEF_BUILDAT_FUNC(profiler_block_end);
	DEF_BUILDAT_FUNC(profiler_data);
	DEF_BUILDAT_FUNC(add_resource_dir);
	DEF_BUILDAT_FUNC(render_scene_to_texture);
	DEF_BUILDAT_FUNC(set_preferred_viewports);
	DEF_BUILDAT_FUNC(set_voxel_data);
	DEF_BUILDAT_FUNC(get_voxel_data);
	DEF_BUILDAT_FUNC(image_set_data);
	DEF_BUILDAT_FUNC(image_set_region);
	DEF_BUILDAT_FUNC(texture_set_region);
	DEF_BUILDAT_FUNC(image_load_data);
	DEF_BUILDAT_FUNC(texture_png);
	DEF_BUILDAT_FUNC(sound_set_data);
	DEF_BUILDAT_FUNC(hold_ref);
	DEF_BUILDAT_FUNC(tree_depth);
	DEF_BUILDAT_FUNC(tree_height);
	DEF_BUILDAT_FUNC(ui_text_scale);
}

} // namespace lua_bindingss

// vim: set noet ts=4 sw=4:
