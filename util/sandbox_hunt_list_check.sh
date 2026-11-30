#!/bin/bash
# tier: quick
# ci
# cost: <1 s (2026-11-30)
# covers: client/core/sandbox_scan/try_exploit.lua extensions/** client/core/**
# [REWORK_SWEEP_1130] client 3: the sandbox hunt's list of extensions is by
# hand (the sandbox cannot list a directory), and pause_menu went unhunted
# for a month. Every directory with an init.lua in extensions/ and
# client/core/ is in the hunt's list or on its "Left out:" line, and every
# name in either is such a directory; the file parses.
#   util/sandbox_hunt_list_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
cd "$(dirname "$0")/.."
f=client/core/sandbox_scan/try_exploit.lua
luajit -bl "$f" > /dev/null || fail "$f does not parse"
listed=$(sed -n '/local extnames = {/,/}/p' "$f" | grep -oP '^\s*"\K[a-z0-9_]+(?=",)')
left=$(grep -oP '^\s*-- Left out: \K.*' "$f")
[ -n "$listed" ] && [ -n "$left" ] || fail "no list or no \"Left out:\" line in $f"
named=$(printf '%s\n' $listed $left | sort)
dirs=$(ls extensions/*/init.lua client/core/*/init.lua | cut -d/ -f2- | sed 's,/init.lua$,,; s,^core/,,' | sort)
[ "$named" = "$dirs" ] ||
	fail "the hunt's list against the directories (< named, > there): $(diff <(echo "$named") <(echo "$dirs") | grep '^[<>]' | tr '\n' ' ')"
echo "PASS: $(echo "$listed" | wc -l) hunted, $(echo $left | wc -w) left out, of $(echo "$dirs" | wc -l)"
