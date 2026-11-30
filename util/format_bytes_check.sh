#!/bin/bash
# tier: quick
# ci
# cost: ~2s (2026-11-30)
# covers: src/interface/text_util.h extensions/ui_utils/init.lua
# [REWORK_SWEEP_1130] apps 10: the C++ format_bytes() says a size as
# ui_utils' format_bytes() does (its asserts have the same four values).
#   util/format_bytes_check.sh
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "${t:?}"' EXIT
cat > "$t/c.cpp" <<'CPP'
#include "interface/text_util.h"
#include <cassert>
#include <cstdio>
using interface::format_bytes;
int main()
{
	assert(format_bytes(512) == "512 B");
	assert(format_bytes(4300) == "4.2 KB");
	assert(format_bytes(36700160) == "35 MB");
	assert(format_bytes(1717986918) == "1.6 GB");
	assert(format_bytes(0) == "0 B");
	assert(format_bytes(1023) == "1023 B");
	assert(format_bytes(1024) == "1.0 KB");
	assert(format_bytes(5 * 1024 * 1024) == "5.0 MB");
	assert(format_bytes(2000LL * 1024 * 1024 * 1024) == "2000 GB");
	printf("PASS: format_bytes\n");
	return 0;
}
CPP
c++ -std=c++11 -I"$here/src" -o "$t/c" "$t/c.cpp"
"$t/c"
