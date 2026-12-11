// SPDX-License-Identifier: Apache-2.0 OR MIT
// [FP_FURNITURE_GLB] An uploaded GLB as the floor planner's server reads
// it: glb::sanitize() (apps/floorplanner/main/glb.h; tinygltf, the
// accessors, the node tree, the shrinking, stb_image's decode of the
// texture and the PNG it writes), and what comes out through glb::check(),
// which a plan file's model goes through on import. The server runs this
// in a child process with memory and time limits, so a slow parse or a
// big allocation is out of scope here as for the client loaders; memory
// corruption is what this looks for. The first byte picks the triangle
// cap, so the shrinking runs on small inputs too.
#define STB_IMAGE_IMPLEMENTATION
#define STB_IMAGE_STATIC
#define STBI_ONLY_PNG
#define STBI_ONLY_JPEG
#define STBI_NO_STDIO
#define STBI_MAX_DIMENSIONS 8192
#include <STB/stb_image.h>
#define GLB_SANITIZE
#include "apps/floorplanner/main/glb.h"
#include <cstdint>

extern "C" int __lsan_is_turned_off() { return 1; }

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	if(size < 1)
		return 0;
	const uint32_t cap = 1 + data[0] * 16;
	const std::string in((const char*)data + 1, size - 1);
	std::string out;
	glb::ModelFile m;
	if(glb::sanitize(in, cap, out).empty() &&
			(!glb::check(out, m).empty() || m.idx.size() / 3 > cap))
		__builtin_trap();
	// and the import's check on the raw bytes
	glb::check(in, m);
	return 0;
}
