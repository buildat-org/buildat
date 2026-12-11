// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// [FP_FURNITURE_GLB] An uploaded GLB made into what a plan keeps of it:
// glb::sanitize() parses the untrusted file (tinygltf, no external files
// or URIs, no image decoding of its own), refuses what it cannot read
// (NaN/Inf, an accessor past its buffer, an index past its vertices, a
// required extension) and shrinks what is too heavy rather than refusing
// it: the triangles of every mesh of its scene, placed by their nodes,
// made at most `max_tris` by vertex clustering, and the first baseColor
// texture decoded (PNG/JPEG, stb_image) and re-encoded as a PNG of at most
// TEX_SIDE a side. Skins, animations, morph targets, cameras and optional
// extensions are not read (the model's rest pose). main.cpp runs it in a
// confined child process only (start_model_job()); util/fuzz/glb_fuzz.cpp
// fuzzes it.
//
// The result, a ModelFile packed (cereal's portable binary, as the client
// reads it: editor.lua's model_mesh): bounded numeric arrays a vertex, the
// mesh in the engine's left-handed frame (glTF's X mirrored, as Urho3D's
// GLTFLoader does), quantized over its bounding box, and the PNG.
// glb::check() is what a plan file's model goes through on import.
//
// The includer defines stb_image's implementation (main.cpp's, static).
#pragma once
#define TINYGLTF_IMPLEMENTATION
#define TINYGLTF_NO_STB_IMAGE
#define TINYGLTF_NO_STB_IMAGE_WRITE
#define TINYGLTF_NO_EXTERNAL_IMAGE
#define TINYGLTF_NOEXCEPTION
#define JSON_NOEXCEPTION
#include <../ThirdParty/tinygltf/tiny_gltf.h>
#define STB_IMAGE_WRITE_IMPLEMENTATION
#define STB_IMAGE_WRITE_STATIC
#define STBI_WRITE_NO_STDIO
#include <STB/stb_image_write.h>
#include <cereal/archives/portable_binary.hpp>
#include <cereal/types/vector.hpp>
#include <cereal/types/string.hpp>
#include <unordered_map>
#include <algorithm>
#include <sstream>
#include <cstring>
#include <cmath>

namespace glb {

static const char *MAGIC = "fpmodel1";
// An upload at most: what phone-photo tools and Sketchfab models are; the
// shrinking happens here
static const size_t MAX_FILE = 50 * 1024 * 1024;
// A model's triangles kept at most, and what it may have before shrinking
static const uint32_t MAX_TRIS = 50000;
static const uint64_t MAX_IN_TRIS = 4000000;
static const int TEX_SIDE = 1024;
// A model's size at most, mm a side
static const int32_t MAX_MM = 100000;

struct ModelFile
{
	std::string magic;
	// The bounding box, mm (x, y, z)
	int32_t size[3] = {0, 0, 0};
	// A vertex: its place over the box, -32767 one side to 32767 the
	// other (y: the bottom to the top); its normal times 32767; its
	// texture coordinate times UV_SCALE; its colour, r g b, and 255 where
	// its face has the texture, 0 where not (the alpha is not drawn)
	std::vector<int16_t> pos, nrm;
	std::vector<int32_t> uv;
	std::vector<uint8_t> col;
	// Three vertices a triangle, the engine's winding
	std::vector<int32_t> idx;
	std::string png;

	template<class Archive>
	void serialize(Archive &archive){
		archive(magic, size[0], size[1], size[2], pos, nrm, uv, col, idx, png);
	}
};
static const float UV_SCALE = 8192.f;

// What the child that reads an upload writes back (main.cpp's
// start_model_job(), src/server/fp_glb_child.cpp): why not, or the
// ModelFile packed
struct Out
{
	std::string error;
	std::string file;
	template<class Archive>
	void serialize(Archive &archive){
		archive(error, file);
	}
};

// Whether the bytes are laid out as a packed ModelFile: each string's and
// array's declared count within the bytes left, before cereal sizes
// anything by it
static bool fits(const std::string &d)
{
	size_t at = 1; // (portable_binary's byte order flag)
	auto count = [&](size_t each){
		uint64_t n;
		if(d.size() < at || d.size() - at < 8)
			return false;
		memcpy(&n, d.data() + at, 8);
		at += 8;
		if(n > (d.size() - at) / each)
			return false;
		at += n * each;
		return true;
	};
	if(!count(1))
		return false;
	if(d.size() - at < 12)
		return false;
	at += 12;
	for(size_t each : {2, 2, 4, 1, 4, 1})
		if(!count(each))
			return false;
	return at == d.size();
}

static std::string pack(const ModelFile &m)
{
	std::ostringstream os(std::ios::binary);
	{
		cereal::PortableBinaryOutputArchive ar(os);
		ar(m);
	}
	return os.str();
}

// Whether the bytes are a ModelFile within the limits; why not, or ""
// (fits() first: no count past the bytes there reaches cereal)
static std::string check(const std::string &data, ModelFile &m)
{
	if(data.empty() || data[0] != 1 || !fits(data))
		return "Not a model file";
	try {
		std::istringstream is(data, std::ios::binary);
		cereal::PortableBinaryInputArchive ar(is);
		ar(m);
	} catch(...){
		return "Not a model file";
	}
	if(m.magic != MAGIC)
		return "Not a model file";
	for(int32_t s : m.size)
		if(s < 1 || s > MAX_MM)
			return "A model's size is 1 mm to 100 m a side";
	const size_t n = m.pos.size() / 3;
	if(m.pos.size() % 3 || m.nrm.size() != m.pos.size() ||
			m.uv.size() != n * 2 || m.col.size() != n * 4 ||
			m.idx.size() % 3 || m.idx.size() / 3 > MAX_TRIS ||
			n > 3 * (size_t)MAX_TRIS)
		return "A model's arrays do not match";
	for(int32_t i : m.idx)
		if(i < 0 || (size_t)i >= n)
			return "A model's triangle is past its vertices";
	if(!m.png.empty() && m.png.compare(0, 8, "\x89PNG\r\n\x1a\n", 8) != 0)
		return "A model's texture is not a PNG";
	return "";
}

namespace detail {
namespace tg = tinygltf;

static bool no_exists(const std::string&, void*) { return false; }
static std::string no_expand(const std::string &p, void*) { return p; }
static bool no_read(std::vector<unsigned char>*, std::string *err,
		const std::string&, void*)
{
	if(err)
		*err = "external files are not allowed";
	return false;
}
static bool no_write(std::string *err, const std::string&,
		const std::vector<unsigned char>&, void*)
{
	if(err)
		*err = "writing is not allowed";
	return false;
}
// An image's bytes as they are, for a data: URI only (tinygltf has decoded
// it into a vector of its own); one in a buffer view is read by
// image_bytes() with its bounds checked, which tinygltf 2.5 does not
static bool keep_image(tg::Image *image, const int, std::string*,
		std::string*, int, int, const unsigned char *bytes, int size, void*)
{
	if(image->bufferView < 0 && size > 0 && size <= (int)MAX_FILE)
		image->image.assign(bytes, bytes + size);
	image->as_is = true;
	return true;
}

// A buffer view's bytes, bounds checked
static bool view_bytes(const tg::Model &g, int view, const unsigned char *&p,
		size_t &len, size_t &stride)
{
	if(view < 0 || (size_t)view >= g.bufferViews.size())
		return false;
	const tg::BufferView &v = g.bufferViews[view];
	if(v.buffer < 0 || (size_t)v.buffer >= g.buffers.size())
		return false;
	const std::vector<unsigned char> &b = g.buffers[v.buffer].data;
	if(v.byteOffset > b.size() || v.byteLength > b.size() - v.byteOffset)
		return false;
	p = b.data() + v.byteOffset;
	len = v.byteLength;
	stride = v.byteStride;
	return true;
}

// An accessor's values as floats, `comps` a value (its type's), checked
// against its view and finite; false for a bad one
static bool read_floats(const tg::Model &g, int acc, int comps,
		std::vector<float> &out)
{
	if(acc < 0 || (size_t)acc >= g.accessors.size())
		return false;
	const tg::Accessor &a = g.accessors[acc];
	if(a.sparse.isSparse || tg::GetNumComponentsInType(a.type) != comps)
		return false;
	const int cs = tg::GetComponentSizeInBytes(a.componentType);
	if(cs <= 0 || a.componentType == TINYGLTF_COMPONENT_TYPE_DOUBLE ||
			a.componentType == TINYGLTF_COMPONENT_TYPE_INT ||
			a.componentType == TINYGLTF_COMPONENT_TYPE_UNSIGNED_INT)
		return false;
	const unsigned char *p;
	size_t len, stride;
	if(!view_bytes(g, a.bufferView, p, len, stride))
		return false;
	const size_t elem = (size_t)cs * comps;
	if(!stride)
		stride = elem;
	if(stride < elem || a.count > 16 * 1024 * 1024 || a.byteOffset > len)
		return false;
	if(a.count && (len - a.byteOffset < elem ||
			(a.count - 1) > (len - a.byteOffset - elem) / stride))
		return false;
	out.resize(a.count * comps);
	for(size_t i = 0; i < a.count; i++){
		const unsigned char *q = p + a.byteOffset + i * stride;
		for(int k = 0; k < comps; k++, q += cs){
			float f;
			switch(a.componentType){
			case TINYGLTF_COMPONENT_TYPE_FLOAT:
				memcpy(&f, q, 4);
				break;
			case TINYGLTF_COMPONENT_TYPE_UNSIGNED_BYTE:
				f = *q / (a.normalized ? 255.f : 1.f);
				break;
			case TINYGLTF_COMPONENT_TYPE_BYTE:
				f = std::max(-1.f, (signed char)*q / (a.normalized ? 127.f : 1.f));
				break;
			case TINYGLTF_COMPONENT_TYPE_UNSIGNED_SHORT: {
				uint16_t s;
				memcpy(&s, q, 2);
				f = s / (a.normalized ? 65535.f : 1.f);
				break;
			}
			case TINYGLTF_COMPONENT_TYPE_SHORT: {
				int16_t s;
				memcpy(&s, q, 2);
				f = std::max(-1.f, s / (a.normalized ? 32767.f : 1.f));
				break;
			}
			default:
				return false;
			}
			if(!std::isfinite(f))
				return false;
			out[i * comps + k] = f;
		}
	}
	return true;
}

// An index accessor's values, each under n
static bool read_indices(const tg::Model &g, int acc, size_t n,
		std::vector<uint32_t> &out)
{
	if(acc < 0 || (size_t)acc >= g.accessors.size())
		return false;
	const tg::Accessor &a = g.accessors[acc];
	const int cs = tg::GetComponentSizeInBytes(a.componentType);
	if(a.sparse.isSparse || a.type != TINYGLTF_TYPE_SCALAR ||
			(a.componentType != TINYGLTF_COMPONENT_TYPE_UNSIGNED_BYTE &&
			a.componentType != TINYGLTF_COMPONENT_TYPE_UNSIGNED_SHORT &&
			a.componentType != TINYGLTF_COMPONENT_TYPE_UNSIGNED_INT))
		return false;
	const unsigned char *p;
	size_t len, stride;
	if(!view_bytes(g, a.bufferView, p, len, stride))
		return false;
	if(!stride)
		stride = cs;
	if(stride < (size_t)cs || a.count > 64 * 1024 * 1024 || a.byteOffset > len)
		return false;
	if(a.count && (len - a.byteOffset < (size_t)cs ||
			(a.count - 1) > (len - a.byteOffset - cs) / stride))
		return false;
	out.resize(a.count);
	for(size_t i = 0; i < a.count; i++){
		const unsigned char *q = p + a.byteOffset + i * stride;
		uint32_t v = 0;
		if(cs == 1)
			v = *q;
		else if(cs == 2){
			uint16_t s;
			memcpy(&s, q, 2);
			v = s;
		} else
			memcpy(&v, q, 4);
		if(v >= n)
			return false;
		out[i] = v;
	}
	return true;
}

// A column-major 4 x 4
struct Mat { double m[16]; };
static Mat mul(const Mat &a, const Mat &b)
{
	Mat r;
	for(int c = 0; c < 4; c++)
		for(int i = 0; i < 4; i++){
			double s = 0;
			for(int k = 0; k < 4; k++)
				s += a.m[k * 4 + i] * b.m[c * 4 + k];
			r.m[c * 4 + i] = s;
		}
	return r;
}
static Mat local_matrix(const tg::Node &n)
{
	Mat r = {{1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1}};
	if(n.matrix.size() == 16){
		for(int i = 0; i < 16; i++)
			r.m[i] = n.matrix[i];
		return r;
	}
	double t[3] = {0, 0, 0}, s[3] = {1, 1, 1}, q[4] = {0, 0, 0, 1};
	if(n.translation.size() == 3)
		for(int i = 0; i < 3; i++) t[i] = n.translation[i];
	if(n.scale.size() == 3)
		for(int i = 0; i < 3; i++) s[i] = n.scale[i];
	if(n.rotation.size() == 4)
		for(int i = 0; i < 4; i++) q[i] = n.rotation[i];
	const double x = q[0], y = q[1], z = q[2], w = q[3];
	const double R[9] = {
		1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w),
		2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w),
		2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y)};
	for(int c = 0; c < 3; c++)
		for(int i = 0; i < 3; i++)
			r.m[c * 4 + i] = R[c * 3 + i] * s[c];
	for(int i = 0; i < 3; i++)
		r.m[12 + i] = t[i];
	return r;
}

// The mesh as gathered: a vertex's place, normal, uv, colour and whether
// its face has the texture
struct Vert { float p[3], n[3], uv[2], c[4]; bool tex; };
struct Mesh
{
	std::vector<Vert> v;
	std::vector<uint32_t> t;
};

struct Gather
{
	const tg::Model &g;
	Mesh &mesh;
	int tex_image = -1; // the texture kept: an image index
	std::string error;
	size_t visits = 0;

	Gather(const tg::Model &g, Mesh &mesh): g(g), mesh(mesh){}

	void prim(const tg::Primitive &pr, const Mat &m)
	{
		if(pr.mode != -1 && pr.mode != TINYGLTF_MODE_TRIANGLES)
			return; // simplified: points, lines, strips and fans left out
		auto at = [&](const char *name){
			auto it = pr.attributes.find(name);
			return it == pr.attributes.end() ? -1 : it->second;
		};
		std::vector<float> P, N, U, C;
		if(!read_floats(g, at("POSITION"), 3, P)){
			error = "A mesh's positions do not read";
			return;
		}
		const size_t n = P.size() / 3;
		if(at("NORMAL") >= 0 && (!read_floats(g, at("NORMAL"), 3, N) ||
				N.size() != P.size())){
			error = "A mesh's normals do not read";
			return;
		}
		int ccomps = 0;
		if(at("COLOR_0") >= 0){
			const int a = at("COLOR_0");
			ccomps = a < (int)g.accessors.size() &&
					g.accessors[a].type == TINYGLTF_TYPE_VEC3 ? 3 : 4;
			if(!read_floats(g, a, ccomps, C) || C.size() != n * ccomps){
				error = "A mesh's colours do not read";
				return;
			}
		}
		std::vector<uint32_t> I;
		if(pr.indices >= 0){
			if(!read_indices(g, pr.indices, n, I)){
				error = "A mesh's indices do not read";
				return;
			}
		} else {
			I.resize(n);
			for(size_t i = 0; i < n; i++)
				I[i] = i;
		}
		// Its material: the base colour, and its texture if it is the one
		// kept (the first met)
		double base[4] = {1, 1, 1, 1};
		bool tex = false;
		if(pr.material >= 0 && (size_t)pr.material < g.materials.size()){
			const tg::PbrMetallicRoughness &pbr =
					g.materials[pr.material].pbrMetallicRoughness;
			for(size_t k = 0; k < 4 && k < pbr.baseColorFactor.size(); k++)
				base[k] = std::isfinite(pbr.baseColorFactor[k]) ?
						std::min(1.0, std::max(0.0, pbr.baseColorFactor[k])) : 1;
			const int ti = pbr.baseColorTexture.index;
			if(ti >= 0 && (size_t)ti < g.textures.size() &&
					pbr.baseColorTexture.texCoord == 0 && at("TEXCOORD_0") >= 0){
				const int src = g.textures[ti].source;
				if(src >= 0 && (size_t)src < g.images.size() &&
						(tex_image < 0 || tex_image == src)){
					tex_image = src;
					tex = true;
				}
			}
		}
		if(tex && (!read_floats(g, at("TEXCOORD_0"), 2, U) ||
				U.size() != n * 2)){
			error = "A mesh's texture coordinates do not read";
			return;
		}
		if(mesh.t.size() / 3 + I.size() / 3 > MAX_IN_TRIS ||
				mesh.v.size() + n > 2 * MAX_IN_TRIS){
			error = "The model has over "+std::to_string(MAX_IN_TRIS / 1000000)+
					" million triangles";
			return;
		}
		// Placed by the node and mirrored in X (glTF is right-handed);
		// normals by the inverse transpose (the cofactors)
		const double *a = m.m;
		double cof[9] = {
			a[5] * a[10] - a[6] * a[9], a[6] * a[8] - a[4] * a[10], a[4] * a[9] - a[5] * a[8],
			a[2] * a[9] - a[1] * a[10], a[0] * a[10] - a[2] * a[8], a[1] * a[8] - a[0] * a[9],
			a[1] * a[6] - a[2] * a[5], a[2] * a[4] - a[0] * a[6], a[0] * a[5] - a[1] * a[4]};
		const double det = a[0] * cof[0] + a[4] * cof[1] + a[8] * cof[2];
		const uint32_t first = mesh.v.size();
		for(size_t i = 0; i < n; i++){
			Vert v;
			const float *p = &P[i * 3];
			for(int r = 0; r < 3; r++)
				v.p[r] = a[r] * p[0] + a[4 + r] * p[1] + a[8 + r] * p[2] + a[12 + r];
			v.p[0] = -v.p[0];
			if(!N.empty()){
				const float *q = &N[i * 3];
				double o[3];
				for(int r = 0; r < 3; r++)
					o[r] = cof[r * 3] * q[0] + cof[r * 3 + 1] * q[1] + cof[r * 3 + 2] * q[2];
				const double l = std::sqrt(o[0] * o[0] + o[1] * o[1] + o[2] * o[2]);
				for(int r = 0; r < 3; r++)
					v.n[r] = l > 1e-12 ? o[r] / l : 0;
				v.n[0] = -v.n[0];
			} else {
				v.n[0] = v.n[1] = v.n[2] = 0;
			}
			v.uv[0] = tex ? U[i * 2] : 0;
			v.uv[1] = tex ? U[i * 2 + 1] : 0;
			// (glTF's factors and vertex colours are linear; a vertex's
			// colour here is sRGB, as the palette's and the texture's are)
			for(int k = 0; k < 4; k++)
				v.c[k] = std::pow(std::max(0.0, base[k] * (k < ccomps ? C[i * ccomps + k] : 1)),
						k < 3 ? 1 / 2.2 : 1);
			v.tex = tex;
			for(float f : v.p)
				if(!std::isfinite(f) || std::fabs(f) > 1e6f){
					error = "A mesh's placed positions are out of range";
					return;
				}
			mesh.v.push_back(v);
		}
		// Mirrored: the winding turns, and again with a mirroring node
		const bool flip = det >= 0;
		for(size_t i = 0; i + 2 < I.size(); i += 3){
			mesh.t.push_back(first + I[i]);
			mesh.t.push_back(first + I[flip ? i + 2 : i + 1]);
			mesh.t.push_back(first + I[flip ? i + 1 : i + 2]);
		}
	}

	void node(int i, const Mat &parent, int depth)
	{
		if(!error.empty())
			return;
		if(i < 0 || (size_t)i >= g.nodes.size() || depth > 32 ||
				++visits > 100000){
			error = "The model's node tree is too deep or too large";
			return;
		}
		const tg::Node &n = g.nodes[i];
		const Mat m = mul(parent, local_matrix(n));
		for(double d : m.m)
			if(!std::isfinite(d)){
				error = "A node's transform is not finite";
				return;
			}
		if(n.mesh >= 0 && (size_t)n.mesh < g.meshes.size())
			for(const tg::Primitive &pr : g.meshes[n.mesh].primitives)
				if(error.empty())
					prim(pr, m);
		for(int c : n.children)
			node(c, m, depth + 1);
	}
};

// Normals where the file has none: the faces' about each vertex
static void fill_normals(Mesh &m)
{
	std::vector<double> acc(m.v.size() * 3, 0.0);
	std::vector<bool> need(m.v.size());
	for(size_t i = 0; i < m.v.size(); i++)
		need[i] = m.v[i].n[0] == 0 && m.v[i].n[1] == 0 && m.v[i].n[2] == 0;
	for(size_t i = 0; i + 2 < m.t.size(); i += 3){
		const float *a = m.v[m.t[i]].p, *b = m.v[m.t[i + 1]].p, *c = m.v[m.t[i + 2]].p;
		const double u[3] = {b[0] - a[0], b[1] - a[1], b[2] - a[2]};
		const double w[3] = {c[0] - a[0], c[1] - a[1], c[2] - a[2]};
		// (the engine's left-handed, clockwise front: u x w points out)
		const double n[3] = {u[1] * w[2] - u[2] * w[1], u[2] * w[0] - u[0] * w[2],
				u[0] * w[1] - u[1] * w[0]};
		for(int k = 0; k < 3; k++)
			if(need[m.t[i + k]])
				for(int r = 0; r < 3; r++)
					acc[m.t[i + k] * 3 + r] += n[r];
	}
	for(size_t i = 0; i < m.v.size(); i++){
		if(!need[i])
			continue;
		const double *n = &acc[i * 3];
		const double l = std::sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2]);
		for(int r = 0; r < 3; r++)
			m.v[i].n[r] = l > 1e-20 ? n[r] / l : (r == 1);
	}
}

// At most max_tris triangles: the vertices clustered into a grid of cells,
// finer first, each cell's one vertex (the average place, normal and
// colour, the first's uv), the triangles that fold away dropped
// simplified: vertex clustering, not an edge-collapse decimation; a coarse
// grid rounds corners and smears the texture across a seam. Upgrade: a
// quadric error decimator
static void shrink(Mesh &m, uint32_t max_tris)
{
	if(m.t.size() / 3 <= max_tris)
		return;
	float lo[3] = {1e30f, 1e30f, 1e30f}, hi[3] = {-1e30f, -1e30f, -1e30f};
	for(const Vert &v : m.v)
		for(int r = 0; r < 3; r++){
			lo[r] = std::min(lo[r], v.p[r]);
			hi[r] = std::max(hi[r], v.p[r]);
		}
	const float ext = std::max(std::max(hi[0] - lo[0], hi[1] - lo[1]),
			std::max(hi[2] - lo[2], 1e-9f));
	for(int res = 1024; res >= 1; res /= 2){
		const float cell = ext / res;
		std::unordered_map<uint64_t, uint32_t> of;
		std::vector<uint32_t> map(m.v.size());
		std::vector<Vert> out;
		std::vector<uint32_t> cnt;
		for(size_t i = 0; i < m.v.size(); i++){
			const Vert &v = m.v[i];
			uint64_t key = v.tex;
			for(int r = 0; r < 3; r++)
				key = key << 21 | (uint64_t)std::min(res, (int)((v.p[r] - lo[r]) / cell));
			auto ins = of.emplace(key, (uint32_t)out.size());
			if(ins.second){
				out.push_back(v);
				cnt.push_back(1);
			} else {
				Vert &o = out[ins.first->second];
				for(int r = 0; r < 3; r++){
					o.p[r] += v.p[r];
					o.n[r] += v.n[r];
				}
				for(int k = 0; k < 4; k++)
					o.c[k] += v.c[k];
				cnt[ins.first->second]++;
			}
			map[i] = ins.first->second;
		}
		std::vector<uint32_t> t;
		for(size_t i = 0; i + 2 < m.t.size(); i += 3){
			const uint32_t a = map[m.t[i]], b = map[m.t[i + 1]], c = map[m.t[i + 2]];
			if(a == b || b == c || a == c)
				continue;
			t.push_back(a);
			t.push_back(b);
			t.push_back(c);
		}
		if(t.size() / 3 > max_tris && res > 1)
			continue;
		for(size_t i = 0; i < out.size(); i++){
			Vert &o = out[i];
			const float k = 1.f / cnt[i];
			for(int r = 0; r < 3; r++)
				o.p[r] *= k;
			for(int c = 0; c < 4; c++)
				o.c[c] *= k;
			const double l = std::sqrt(o.n[0] * o.n[0] + o.n[1] * o.n[1] + o.n[2] * o.n[2]);
			for(int r = 0; r < 3; r++)
				o.n[r] = l > 1e-20 ? o.n[r] / l : (r == 1);
		}
		m.v.swap(out);
		m.t.swap(t);
		return;
	}
}

static void write_to(void *ctx, void *data, int size)
{
	((std::string*)ctx)->append((const char*)data, size);
}

// The kept image's bytes decoded and made a PNG of at most TEX_SIDE a
// side, its sides powers of two (each texel the average of what it
// covers); "" when it does not decode
static std::string texture_png(const tg::Model &g, int img)
{
	const tg::Image &im = g.images[img];
	const unsigned char *p = im.image.data();
	size_t len = im.image.size(), stride;
	if(im.bufferView >= 0 && !view_bytes(g, im.bufferView, p, len, stride))
		return "";
	if(!len || len > MAX_FILE)
		return "";
	int w = 0, h = 0, n = 0;
	unsigned char *px = stbi_load_from_memory(p, (int)len, &w, &h, &n, 3);
	if(!px)
		return "";
	auto side = [](int s){
		int r = 1;
		while(r * 2 <= s && r * 2 <= TEX_SIDE)
			r *= 2;
		return r;
	};
	const int W = side(w), H = side(h);
	std::vector<unsigned char> out((size_t)W * H * 3);
	for(int y = 0; y < H; y++){
		const int y0 = (int64_t)y * h / H, y1 = std::max(y0 + 1, (int)((int64_t)(y + 1) * h / H));
		for(int x = 0; x < W; x++){
			const int x0 = (int64_t)x * w / W, x1 = std::max(x0 + 1, (int)((int64_t)(x + 1) * w / W));
			uint64_t s[3] = {0, 0, 0};
			for(int j = y0; j < y1; j++)
				for(int i = x0; i < x1; i++)
					for(int k = 0; k < 3; k++)
						s[k] += px[((size_t)j * w + i) * 3 + k];
			const uint64_t c = (uint64_t)(y1 - y0) * (x1 - x0);
			for(int k = 0; k < 3; k++)
				out[((size_t)y * W + x) * 3 + k] = (unsigned char)(s[k] / c);
		}
	}
	stbi_image_free(px);
	std::string png;
	if(!stbi_write_png_to_func(write_to, &png, W, H, 3, out.data(), W * 3))
		return "";
	return png;
}
} // namespace detail

// The GLB's bytes as a packed ModelFile in `out`, at most max_tris
// triangles; "" or why not
static std::string sanitize(const std::string &data, uint32_t max_tris,
		std::string &out)
{
	namespace tg = tinygltf;
	using namespace detail;
	if(data.size() > MAX_FILE)
		return "The model is over "+std::to_string(MAX_FILE >> 20)+" MiB";
	if(data.size() < 12 || data.compare(0, 4, "glTF") != 0)
		return "Not a GLB file (a .gltf with its files apart is not taken)";
	tg::Model g;
	tg::TinyGLTF loader;
	tg::FsCallbacks fs = {&no_exists, &no_expand, &no_read, &no_write, nullptr};
	loader.SetFsCallbacks(fs);
	loader.SetImageLoader(&keep_image, nullptr);
	std::string err, warn;
	if(!loader.LoadBinaryFromMemory(&g, &err, &warn,
			(const unsigned char*)data.data(), (unsigned)data.size(), "")){
		if(err.size() > 200)
			err.resize(200);
		return "The model does not read: "+err;
	}
	if(!g.extensionsRequired.empty())
		return "The model needs "+g.extensionsRequired[0]+", which is not read";
	Mesh mesh;
	Gather ga{g, mesh};
	const Mat id = {{1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1}};
	const int sc = g.defaultScene >= 0 ? g.defaultScene : 0;
	if((size_t)sc >= g.scenes.size())
		return "The model has no scene";
	for(int n : g.scenes[sc].nodes)
		ga.node(n, id, 0);
	if(!ga.error.empty())
		return ga.error;
	if(mesh.t.empty())
		return "The model has no triangles";
	fill_normals(mesh);
	max_tris = std::min(max_tris, MAX_TRIS);
	shrink(mesh, max_tris);
	if(mesh.t.empty())
		return "The model has no triangles";
	if(mesh.t.size() / 3 > max_tris)
		return "The model could not be shrunk to "+std::to_string(max_tris)+
				" triangles";
	ModelFile f;
	f.magic = MAGIC;
	float lo[3] = {1e30f, 1e30f, 1e30f}, hi[3] = {-1e30f, -1e30f, -1e30f};
	for(const Vert &v : mesh.v)
		for(int r = 0; r < 3; r++){
			lo[r] = std::min(lo[r], v.p[r]);
			hi[r] = std::max(hi[r], v.p[r]);
		}
	for(int r = 0; r < 3; r++){
		const double mm = (hi[r] - lo[r]) * 1000.0;
		if(mm > MAX_MM)
			return "The model is over 100 m across";
		f.size[r] = std::max(1, (int)std::lround(mm));
	}
	auto q16 = [](double v){
		return (int16_t)std::lround(std::min(1.0, std::max(-1.0, v)) * 32767);
	};
	for(const Vert &v : mesh.v){
		for(int r = 0; r < 3; r++){
			const double e = hi[r] - lo[r];
			f.pos.push_back(q16(e > 0 ? (v.p[r] - lo[r]) / e * 2 - 1 : 0));
			f.nrm.push_back(q16(v.n[r]));
		}
		for(int k = 0; k < 2; k++)
			f.uv.push_back((int32_t)std::lround(std::min(1e5, std::max(-1e5,
					(double)v.uv[k])) * UV_SCALE));
		for(int k = 0; k < 3; k++)
			f.col.push_back((uint8_t)std::lround(std::min(1.f, std::max(0.f,
					v.c[k])) * 255));
		f.col.push_back(v.tex ? 255 : 0);
	}
	f.idx.assign(mesh.t.begin(), mesh.t.end());
	if(ga.tex_image >= 0)
		f.png = texture_png(g, ga.tex_image);
	// (a texture that does not decode: those faces plain)
	if(f.png.empty())
		for(size_t i = 3; i < f.col.size(); i += 4)
			f.col[i] = 0;
	out = pack(f);
	ModelFile back;
	const std::string why = check(out, back);
	return why.empty() ? "" : "The model came out wrong: "+why;
}

} // namespace glb
