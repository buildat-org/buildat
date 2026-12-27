#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: quick
# ci
# cost: 1s (2026-12-27)
# covers: CMakeLists.txt 3rdparty/Urho3D/bin/** client/** extensions/** builtin/** apps/** src/**
# [WEB_LOAD_TIDY]: CMakeLists.txt leaves a part of Urho3D's bin/Data out of
# the web client and the packages (URHO3D_DATA_LEFT_OUT); a dev tree has all
# of it, and would not notice a file missed.
#   1. Each resource of the engine's directories (Textures/, Materials/,
#      Models/ and so on) named by a literal in the Lua, C++, Rust, XML and
#      JSON that is shipped, the engine's own included, is among what is
#      shipped.
#   2. web/buildat.js, where there is a web build, packs of bin/Data what
#      the list leaves and nothing else.
# simplified: a name put together at run time ("Models/" .. shape) is not
# seen.
#   util/shipped_resources_check.sh
set -u
cd "$(dirname "$0")/.."
python3 - <<'PY'
import fnmatch, os, re, sys
urho = "3rdparty/Urho3D/bin/"
def files(top):
	return [os.path.relpath(os.path.join(d, f), top) for d, _, fs in os.walk(top) for f in fs]
m = re.search(r"\nset\(URHO3D_DATA_LEFT_OUT\n(.*?)\n\)", open("CMakeLists.txt").read(), re.S)
if not m:
	sys.exit("FAIL: no URHO3D_DATA_LEFT_OUT in CMakeLists.txt")
patterns = re.findall(r'^\t"([^"]+)"', m[1], re.M)
data = files(urho + "Data")
for p in patterns:
	if not fnmatch.filter(data, p):
		sys.exit("FAIL: URHO3D_DATA_LEFT_OUT's \"%s\" matches nothing" % p)
out = {f for f in data if any(fnmatch.fnmatchcase(f, p) for p in patterns)}
left = set(data) - out
shipped = left | set(files(urho + "CoreData")) | set(files("client/data"))

dirs = "Fonts|Materials|Models|Particle|PostProcess|RenderPaths|Techniques|Textures|UI|Urho2D"
name = re.compile(r"[\"';:]((?:%s)/[\w /.-]+\.(?!h\b|cpp\b|pkg\b)\w+)" % dirs)
seen, bad = set(), []
for top in ("client", "extensions", "builtin", "apps", "src", "3rdparty/Urho3D/Source/Urho3D",
		urho + "CoreData", urho + "Data"):
	for f in sorted(files(top)):
		if not f.endswith((".lua", ".cpp", ".h", ".c", ".rs", ".xml", ".json")) or f in out:
			continue
		for i, line in enumerate(open(os.path.join(top, f), errors="replace"), 1):
			for n in name.findall(line):
				# Samples' materials: no DDS is loaded, there or not
				if top.startswith(urho) and n.endswith(".dds"):
					continue
				seen.add(n)
				if n not in shipped:
					bad.append("%s/%s:%d: %s%s" % (top, f, i, n,
							" (left out by CMakeLists.txt)" if n in out else ""))
if len(seen) < 30:
	bad.append("only %d names found: the scan is broken" % len(seen))

js = "web/buildat.js"
if os.path.exists(js):
	packed = set(re.findall(r'/urho/bin/Data/([^"]+)"', open(js, errors="replace").read()))
	for n in sorted(packed ^ left):
		bad.append("%s: %s is %s" % (js, n, "packed" if n in packed else "not packed"))
else:
	print("(no web build: what it packs not compared)")
if bad:
	print("\n".join(bad))
	sys.exit("FAIL: %d resources not as shipped" % len(bad))
print("PASS: %d resources named, each shipped; %d of bin/Data's %d files left out" %
		(len(seen), len(out), len(data)))
PY
