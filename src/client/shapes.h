// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
// [FP_ROUND_SHAPES] The triangles of buildat.set_shapes()' shapes
// (src/lua_bindings/mesh.cpp reads the Lua side): each shape's vertices
// handed to emit(const Vertex&) three a triangle, front faces clockwise as
// seen (cross(b - a, c - a) towards the viewer, editor.lua's tri()).
// Urho3D's math headers only, for util/shapes_check.sh.
#pragma once
#include <Vector3.h>
#include <Color.h>
#include <cmath>
#include <cstdint>
#include <vector>

namespace shapes {

using Urho3D::Vector2;
using Urho3D::Vector3;
using Urho3D::Color;

static const float PI2 = 2.f * Urho3D::M_PI;

struct Vertex
{
	Vector3 p, n;
	Color c;
	Vector2 uv;
};

static inline Vector3 unit(const Vector3 &v)
{
	const float l = v.Length();
	return l > 0.f ? v / l : Vector3(0, 0, 0);
}

// A triangle turned to face `facing`, its vertices' normals as given
template<typename F>
void tri(F &emit, Vertex a, Vertex b, Vertex c, const Vector3 &facing)
{
	if((b.p - a.p).CrossProduct(c.p - a.p).DotProduct(facing) < 0.f)
		std::swap(b, c);
	emit(a);
	emit(b);
	emit(c);
}
// A flat triangle facing n
template<typename F>
void flat(F &emit, const Vector3 &a, const Vector3 &b, const Vector3 &c,
		const Vector3 &n, const Color &col, const Vector2 &uv)
{
	tri(emit, Vertex{a, n, col, uv}, Vertex{b, n, col, uv}, Vertex{c, n, col, uv}, n);
}

// The vertices each makes (what set_shapes caps before making any), in 64
// bits: a size_t is 32 on the web, where a count could wrap past the cap
static inline uint64_t tube_count(uint64_t points, int sides)
{
	return points < 2 ? 0 : (points - 1) * (uint64_t)sides * 6;
}
static inline uint64_t box_count() { return 36; }
static inline uint64_t cylinder_count(int sides) { return (uint64_t)sides * 12; }
static inline int sphere_rings(int segments) { return segments / 2 < 2 ? 2 : segments / 2; }
static inline uint64_t sphere_count(int segments)
{
	return (uint64_t)segments * 6 * (sphere_rings(segments) - 1);
}
// set_shapes' bounds, checked before reading what they bound: vertices a
// call; a tube's points (a span makes at least 18 vertices, 3 sides); the
// shapes a list (each one kept makes at least 3)
static const uint64_t MAX_VERTICES = 2000000;
static const uint64_t MAX_TUBE_POINTS = MAX_VERTICES / 18 + 1;
static const uint64_t MAX_SHAPES = MAX_VERTICES / 3;
// Every number given at most this in size (NaN not): metres, 1000 km; the
// products made of them (a sphere's normal multiplies two radii, a
// triangle's facing two lengths) then stay finite in floats
static const double MAX_INPUT = 1e9;
static inline bool usable(double v) { return std::fabs(v) <= MAX_INPUT; }

// A tube of radius r along pts: a ring of `sides` about each point, turned
// along the line (each ring's frame the last one's taken square to the new
// direction: no twist), smooth normals, no end caps; span i (pts[i] to
// pts[i + 1]) in cols[i]. What the floorplanner's runs were in Lua
// (elec_runs3d.lua's sweep(), [FP_RUNS3D_PERF]).
template<typename F>
void tube(F &emit, const std::vector<Vector3> &pts, float r, int sides,
		const std::vector<Color> &cols, const Vector2 &uv)
{
	const size_t n = pts.size();
	if(n < 2)
		return;
	const Vector3 t0 = unit(pts[1] - pts[0]);
	const Vector3 up = std::fabs(t0.y_) < 0.9f ? Vector3(0, 1, 0) : Vector3(1, 0, 0);
	Vector3 nv = unit(up - t0 * up.DotProduct(t0));
	// (n * sides fits a size_t: set_shapes caps n at MAX_TUBE_POINTS)
	std::vector<Vector3> ring(n * sides), norm(n * sides);
	for(size_t i = 0; i < n; i++){
		const Vector3 t = unit(pts[i + 1 < n ? i + 1 : n - 1] - pts[i > 0 ? i - 1 : 0]);
		nv = unit(nv - t * nv.DotProduct(t));
		const Vector3 bv = t.CrossProduct(nv);
		for(int k = 0; k < sides; k++){
			const float a = PI2 * k / sides;
			const Vector3 d = nv * std::cos(a) + bv * std::sin(a);
			ring[i * sides + k] = pts[i] + d * r;
			norm[i * sides + k] = d;
		}
	}
	for(size_t i = 0; i + 1 < n; i++){
		const Color &c = cols[i];
		auto V = [&](size_t j, int k){
			return Vertex{ring[j * sides + k], norm[j * sides + k], c, uv};
		};
		for(int k = 0; k < sides; k++){
			const int k2 = (k + 1) % sides;
			Vertex p = V(i, k), q = V(i + 1, k), q2 = V(i + 1, k2), p2 = V(i, k2);
			tri(emit, p, q, q2, p.n + q.n + q2.n);
			tri(emit, p, q2, p2, p.n + q2.n + p2.n);
		}
	}
}

// A cuboid of 8 corners (the bottom four round it, then the top four above
// them, as framing.lua's cuboid()), any skew: flat faces, each facing away
// from the middle, a quad two triangles (a, b, c and a, c, d)
template<typename F>
void box(F &emit, const Vector3 c[8], const Color &col, const Vector2 &uv)
{
	static const int faces[6][4] = {{0, 1, 2, 3}, {4, 5, 6, 7}, {0, 1, 5, 4},
			{1, 2, 6, 5}, {2, 3, 7, 6}, {3, 0, 4, 7}};
	Vector3 mid = Vector3(0, 0, 0);
	for(int i = 0; i < 8; i++)
		mid += c[i] / 8.f;
	for(const auto &f : faces){
		const Vector3 &a = c[f[0]], &b = c[f[1]], &cc = c[f[2]], &d = c[f[3]];
		const Vector3 n = unit((a + b + cc + d) / 4.f - mid);
		flat(emit, a, b, cc, n, col, uv);
		flat(emit, a, cc, d, n, col, uv);
	}
}

// The x and z axes turned as the rotation taking y to axis `y` turns them
static inline void frame(const Vector3 &y, Vector3 &x, Vector3 &z)
{
	const Vector3 Y(0, 1, 0);
	const float c = Y.DotProduct(y);
	if(c < -0.9999f){
		x = Vector3(1, 0, 0);
		z = Vector3(0, 0, -1);
		return;
	}
	const Vector3 k = Y.CrossProduct(y);
	auto rot = [&](const Vector3 &v){
		return v * c + k.CrossProduct(v) + k * (k.DotProduct(v) / (1.f + c));
	};
	x = rot(Vector3(1, 0, 0));
	z = rot(Vector3(0, 0, 1));
}

// A cylinder from base (its bottom's middle) along axis (to its top's
// middle), its section an ellipse of radii rx and rz (along x and z for an
// upright one; turned with the axis otherwise): a smooth side, flat caps
template<typename F>
void cylinder(F &emit, const Vector3 &base, const Vector3 &axis, float rx,
		float rz, int sides, const Color &col, const Vector2 &uv)
{
	const Vector3 up = unit(axis);
	Vector3 X, Z;
	frame(up.Equals(Vector3(0, 0, 0)) ? Vector3(0, 1, 0) : up, X, Z);
	const Vector3 top = base + axis;
	auto E = [&](int k){
		return X * (rx * std::cos(PI2 * k / sides)) +
				Z * (rz * std::sin(PI2 * k / sides));
	};
	// (an ellipse's normal: its gradient, x / rx^2, times rx rz)
	auto N = [&](int k){
		return unit(X * (rz * std::cos(PI2 * k / sides)) +
				Z * (rx * std::sin(PI2 * k / sides)));
	};
	for(int k = 0; k < sides; k++){
		const int k2 = (k + 1) % sides;
		const Vector3 e = E(k), e2 = E(k2), n = N(k), n2 = N(k2);
		Vertex b{base + e, n, col, uv}, t{top + e, n, col, uv};
		Vertex b2{base + e2, n2, col, uv}, t2{top + e2, n2, col, uv};
		tri(emit, b, t, t2, n + n2);
		tri(emit, b, t2, b2, n + n2);
		flat(emit, base, base + e, base + e2, -up, col, uv);
		flat(emit, top, top + e, top + e2, up, col, uv);
	}
}

// An ellipsoid about c of radii rx, ry, rz: `segments` round, half as many
// rings from pole to pole (at least 2), smooth normals
template<typename F>
void sphere(F &emit, const Vector3 &c, float rx, float ry, float rz,
		int segments, const Color &col, const Vector2 &uv)
{
	const int rings = sphere_rings(segments);
	auto V = [&](int i, int k){
		const float th = Urho3D::M_PI * i / rings;
		const float ph = PI2 * k / segments;
		const Vector3 u(std::sin(th) * std::cos(ph), std::cos(th),
				std::sin(th) * std::sin(ph));
		// (the gradient, u / r, times rx ry rz)
		return Vertex{c + Vector3(u.x_ * rx, u.y_ * ry, u.z_ * rz),
				unit(Vector3(u.x_ * ry * rz, u.y_ * rx * rz, u.z_ * rx * ry)), col, uv};
	};
	for(int i = 0; i < rings; i++){
		for(int k = 0; k < segments; k++){
			const int k2 = (k + 1) % segments;
			Vertex a = V(i, k), b = V(i + 1, k), b2 = V(i + 1, k2), a2 = V(i, k2);
			// (no sliver at a pole: one triangle a segment there)
			if(i > 0)
				tri(emit, a, b, a2, a.n + b.n + a2.n);
			if(i < rings - 1)
				tri(emit, b, b2, a2, b.n + b2.n + a2.n);
		}
	}
}

} // namespace shapes
