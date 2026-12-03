#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 OR MIT
# tier: quick
# cost: ~30s (2026-11-29)
# covers: src/server/state.cpp src/server/rccpp.cpp
# [MODULE_COMPILE_MEMORY] apps/sample_module_calls's modules from an empty
# build cache, with BUILDAT_COMPILE_MEMORY_MB saying a box far smaller
# than any module's compile: a GCC gets the --param flags (and the .so
# says so), the compiles go one at a time for memory, and each one too
# big even alone is warned of and compiled anyway. Then a start that has
# the memory finds every build current: the flags are not in the hash.
# [KIT_CPP_SPLIT] test1 in two units (meta.json "sources"): each its own
# compile, side by side with the memory (on 4 cores or more), linked into
# the one .so, the objects gone after; a unit that does not compile fails
# the start, named in the log and in the module's .compile.log.
# [FILE_SPLITS_1203] Each unit's estimate counts the module's headers it
# includes only: a 64 KiB header in test1.cpp's, not in extra.cpp's.
#   util/compile_memory_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
b="$here/Build/bin/buildat_server"
[ -x "$b" ] || fail "no $b"
c++ --version 2>/dev/null | grep -q "Free Software Foundation" || skip "c++ is not GCC"
check_tmp compile_memory; t=$CHECK_TMP
mkdir -m 0700 "$t/slots"
export BUILDAT_COMPILE_SLOTS="$t/slots"
cp -r "$here/apps/sample_module_calls" "$t/app"
echo 'extern const char test1_extra_mark[] __attribute__((used)) = "test1 extra unit";' \
	> "$t/app/test1/extra.cpp"
sed -i 's/^{/{\n\t"sources": ["extra.cpp"],/' "$t/app/test1/meta.json"
# [FILE_SPLITS_1203] A 64 KiB header test1.cpp includes and extra.cpp not
yes '//' | head -n 22000 > "$t/app/test1/big.h"
sed -i '1i #include "test1/big.h"' "$t/app/test1/test1.cpp"
cd "$here/Build" || fail "no Build/"
run(){ # <MiB> <log> [build dir] [app]
	BUILDAT_COMPILE_MEMORY_MB=$1 BUILDAT_COMPILE_RESERVE_MB=0 BUILDAT_UNCONFINED=1 \
		timeout 300 "$b" -l 5 --compile-only -m "${4:-$t/app}" \
		-D "$t/user" -C "$t/cache" -r "${3:-$t/build}" > "$2" 2>&1
}
run 64 "$t/small.log" || fail "the start on 64 MiB failed: $(tail -3 "$t/small.log")"
grep -aq "test1: compiled with --param ggc-min-expand=10 --param ggc-min-heapsize=65536" \
	"$t/small.log" || fail "no params said for test1: $(grep -a "param\|Compil" "$t/small.log" | head -5)"
grep -aq "ggc-min-expand=10" "$t/build/"*test1.so ||
	fail "test1's .so was not built with the params"
grep -aq "at most 1 at once, no more for memory" "$t/small.log" ||
	fail "not one at a time for memory: $(grep -a "Compiled" "$t/small.log")"
grep -aq "W.*test1: its compile's estimated peak, [0-9]* MiB, is past the 64 MiB available; compiling it anyway" \
	"$t/small.log" || fail "no warning for test1: $(grep -a "W " "$t/small.log" | head -3)"
grep -aq "W.*test1:extra.cpp: its compile's estimated peak, [0-9]* MiB, is past the 64 MiB" \
	"$t/small.log" || fail "no warning for test1's second unit: $(grep -a "W " "$t/small.log" | head -3)"
n=$(grep -ac "is past the 64 MiB available" "$t/small.log")
kib(){ sed -n "s/.* $1: \([0-9]*\) KiB of its own sources.*/\1/p" "$t/small.log" | head -1; }
main_kib=$(kib test1); extra_kib=$(kib test1:extra.cpp)
[ "${main_kib:-0}" -ge 64 ] && [ -n "$extra_kib" ] && [ "$extra_kib" -lt 64 ] ||
	fail "test1.cpp should count big.h (>= 64 KiB) and extra.cpp not: $(grep -a "KiB of its own" "$t/small.log" | grep -a test1)"
grep -aq "test1 extra unit" "$t/build/"*test1.so || fail "test1's .so lacks its second unit"
ls "$t/build/"*.o 2>/dev/null && fail "objects left in the build cache"
grep -aq "^== .*/test1/extra.cpp ==" "$t/build/"*test1.so.compile.log &&
	grep -aq "^== the link ==" "$t/build/"*test1.so.compile.log ||
	fail "test1's .compile.log does not name its units and the link"

run 100000 "$t/big.log" || fail "the second start failed: $(tail -3 "$t/big.log")"
grep -aq "STATUS Compiling\|the cached hash differs\|compiled with --param" "$t/big.log" &&
	fail "the second start compiled: $(grep -a "Compiling\|differs" "$t/big.log" | head -3)"
grep -aq "STATUS Loading test1" "$t/big.log" || fail "test1 not loaded from the cache"

# With the memory, test1's two units side by side
run 100000 "$t/par.log" "$t/build2" || fail "the start with the memory failed: $(tail -3 "$t/par.log")"
if [ "$(nproc)" -ge 4 ]; then
	# The running ones' names in no set order
	grep -a "STATUS Compiling .*test1:extra.cpp" "$t/par.log" |
		grep -aqE "(Compiling|,) test1( \(|,)" ||
		fail "test1's units not side by side: $(grep -a "STATUS Compil" "$t/par.log" | head -5)"
	par="test1's units side by side"
else
	par="test1's units not side by side, $(nproc) cores"
fi
grep -aq "test1 extra unit" "$t/build2/"*test1.so || fail "test1's .so lacks its second unit (with the memory)"

# A unit that does not compile fails the start, by its name
cp -r "$t/app" "$t/app2"
echo "this does not compile" >> "$t/app2/test1/extra.cpp"
run 100000 "$t/bad.log" "$t/build3" "$t/app2" && fail "a broken unit started"
grep -aq "W.*test1:extra.cpp: .*/test1/extra.cpp did not compile" "$t/bad.log" &&
	grep -aq "Error compiling module test1" "$t/bad.log" ||
	fail "the failure does not name the unit: $(grep -a "W " "$t/bad.log" | tail -3)"
grep -aA3 "^== .*/test1/extra.cpp ==" "$t/build3/"*test1.so.compile.log | grep -aq "error" ||
	fail "test1's .compile.log lacks the unit's error"
ls "$t/build3/"*.o 2>/dev/null && fail "objects left after the failure"
echo "PASS: test1.cpp counts $main_kib KiB, extra.cpp $extra_kib; on 64 MiB the params, one at a time, $n warned of and built; the same builds current with memory to spare; $par, linked; a broken unit named"
