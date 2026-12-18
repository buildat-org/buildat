#!/bin/bash
# tier: quick
# ci
# cost: ~3s (2026-12-18)
# covers: src/client/shapes.h
# [FP_ROUND_SHAPES] buildat.set_shapes()' triangles: each shape's vertex
# count is what set_shapes reserves, normals unit length, the bounds the
# shape's, and every triangle wound to face out (cross(b - a, c - a) along
# its normals, away from the shape's middle or axis).
#   util/shapes_check.sh
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "${t:?}"' EXIT
cat > "$t/c.cpp" <<'CPP'
#include "client/shapes.h"
#include <cassert>
#include <cstdio>
using namespace shapes;
static std::vector<Vertex> out;
static void emit(const Vertex &v) { out.push_back(v); }
// Every normal unit, every triangle facing out from `out_of(p)`, the
// bounds lo..hi (within e)
template<typename O>
static void check(const char *what, size_t count, Vector3 lo, Vector3 hi, O out_of)
{
	printf("%s: %zu vertices\n", what, out.size());
	assert(out.size() == count && count % 3 == 0);
	Vector3 a = out[0].p, b = out[0].p;
	for(size_t i = 0; i < out.size(); i += 3){
		Vector3 m = (out[i].p + out[i + 1].p + out[i + 2].p) / 3.f;
		Vector3 c = (out[i + 1].p - out[i].p).CrossProduct(out[i + 2].p - out[i].p);
		Vector3 n = out[i].n + out[i + 1].n + out[i + 2].n;
		assert(c.DotProduct(n) > 0.f);
		assert(c.DotProduct(out_of(m)) > 0.f);
		for(int k = 0; k < 3; k++){
			const Vertex &v = out[i + k];
			assert(std::fabs(v.n.Length() - 1.f) < 1e-4f);
			assert(v.c == Color(1, 0.5f, 0.25f) && v.uv == Vector2(0.5f, 0));
			a = Vector3(std::min(a.x_, v.p.x_), std::min(a.y_, v.p.y_), std::min(a.z_, v.p.z_));
			b = Vector3(std::max(b.x_, v.p.x_), std::max(b.y_, v.p.y_), std::max(b.z_, v.p.z_));
		}
	}
	assert((a - lo).Length() < 1e-3f && (b - hi).Length() < 1e-3f);
	out.clear();
}
int main()
{
	const Color col(1, 0.5f, 0.25f);
	const Vector2 uv(0.5f, 0);
	auto from = [](Vector3 c){ return [c](Vector3 p){ return p - c; }; };
	// A sheared box: the top four moved along x
	Vector3 c[8] = {{0, 0, 0}, {2, 0, 0}, {2, 0, 1}, {0, 0, 1},
			{1, 3, 0}, {3, 3, 0}, {3, 3, 1}, {1, 3, 1}};
	box(emit, c, col, uv);
	check("box", box_count(), Vector3(0, 0, 0), Vector3(3, 3, 1), from(Vector3(1.5f, 1.5f, 0.5f)));
	// An upright elliptic cylinder, and one lying along x
	cylinder(emit, Vector3(1, 0, 1), Vector3(0, 2, 0), 1, 0.5f, 16, col, uv);
	check("cylinder", cylinder_count(16), Vector3(0, 0, 0.5f), Vector3(2, 2, 1.5f),
			[](Vector3 p){ return p.y_ < 1e-3f ? Vector3(0, -1, 0) : p.y_ > 2 - 1e-3f ?
					Vector3(0, 1, 0) : Vector3(p.x_ - 1, 0, p.z_ - 1); });
	cylinder(emit, Vector3(0, 0, 0), Vector3(4, 0, 0), 1, 1, 8, col, uv);
	check("cylinder x", cylinder_count(8), Vector3(0, -1, -1), Vector3(4, 1, 1),
			[](Vector3 p){ return p.x_ < 1e-3f ? Vector3(-1, 0, 0) : p.x_ > 4 - 1e-3f ?
					Vector3(1, 0, 0) : Vector3(0, p.y_, p.z_); });
	// An ellipsoid
	sphere(emit, Vector3(0, 1, 0), 2, 1, 0.5f, 16, col, uv);
	check("sphere", sphere_count(16), Vector3(-2, 0, -0.5f), Vector3(2, 2, 0.5f),
			from(Vector3(0, 1, 0)));
	// A tube round a corner, its second span in another colour
	std::vector<Vector3> pts = {{0, 0, 0}, {1, 0, 0}, {1, 0, 1}};
	std::vector<Color> cols = {col, Color(0, 1, 0)};
	tube(emit, pts, 0.1f, 8, cols, uv);
	assert(out.size() == tube_count(3, 8) && out.back().c == Color(0, 1, 0));
	for(auto &v : out)
		v.c = col;
	// (out from the nearest point of the line)
	check("tube", tube_count(3, 8), Vector3(0, -0.1f, -0.1f), Vector3(1.1f, 0.1f, 1),
			[](Vector3 p){
				Vector3 a(std::min(std::max(p.x_, 0.f), 1.f), 0, 0);
				Vector3 b(1, 0, std::min(std::max(p.z_, 0.f), 1.f));
				return (p - a).Length() < (p - b).Length() ? p - a : p - b;
			});
	printf("PASS: shapes\n");
	return 0;
}
CPP
c++ -std=c++11 -I"$here/src" -isystem "$here/3rdparty/Urho3D/Source/Urho3D/Math" \
	-isystem "$here/3rdparty/Urho3D/Build/include" -o "$t/c" "$t/c.cpp"
"$t/c"
