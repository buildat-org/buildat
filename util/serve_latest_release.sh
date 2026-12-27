#!/bin/bash
# Runs apps on the newest GitHub release's Linux web-precompiled archive,
# and moves to each newer release as it appears. For testing servers in a
# terminal (a GNU screen): it stays in the foreground, the servers' output
# is its own, and Ctrl+C stops them all.
#
#   util/serve_latest_release.sh <game> <port> <user dir> [server options...]
#           [-- <game> <port> <user dir> [server options...]]...
#   util/serve_latest_release.sh floorplanner 29500 ~/buildat-user -T 127.0.0.1
#   util/serve_latest_release.sh floorplanner 29500 ~/fp-user -- vanilla 30000 ~/vanilla-user
#   AITTA=https://aitta.example util/serve_latest_release.sh someone/lamps 29500 ~/lamps-user
#
# **An app from an Aitta** ([AITTA_SERVE]): a game <author>/<name> (a slash
# tells it from the release's own apps) runs the newest version installed
# under <user dir>/installed/<fp>/<name>/ (fp its key's, its manifest's
# author <author>), which
#   bin/buildat aitta install <Aitta> <author>/<name> <user dir>
# (in a release's directory) puts there; the server calls it
# <fp>.<name>, as its saves under <user dir>/apps/. Its version moves
# only when told: with AITTA=<the Aitta's address>, each update check
# installs the app's newest listed release there and restarts onto it as
# for a new engine release, with the same wait and warning; without it the
# installed version stays. Not installed and no AITTA: the script says how
# and stops. **A new release installs the newest listed itself**
# ([SERVE_APP_ON_NEW_RELEASE]), with its own bin/buildat, once, before it
# compiles the app: an older release's may be unable to fetch one that the new
# release needs. The server stays on what it runs until the switch; if the
# release is refused, what it installed is removed again. **A delisted release** ([SERVE_DELISTED]): each check also
# reads the Aitta's list of what it delisted, and why. The running
# release delisted as malware or CSAM is stopped, a stand-in on its port
# saying it was withdrawn by its Aitta, until a newer listed release is
# installed and compiled. Delisted for another reason: said once in the
# log, and it runs on. simplified: no rollback to an older listed version;
# for one, stop this script, remove the withdrawn version's directory under
# installed/, and start it again -- the newest one left runs.
# **Saves across an app's versions** ([SERVE_SAVES_ON_UPDATE]): a save stays
# with the release that made it, and that is the player's choice on a desk; a
# server has moved on, so an Aitta app is always started with
# aitta_move_saves=1 (every start: a save moves when it is opened, which for a
# world may be long after). Before a version's first start, with the server
# stopped, saves/ is copied to saves_before/<id>-<port>/ under
# BUILDAT_SERVE_DIR, the last copy kept; a copy that fails leaves the server on
# the version before. A version that exits with a failure within
# APP_TRIAL_SECONDS (300) of its first start goes back to the version before,
# with the copy, and is not tried again until this script is started again; a
# newer one is. What it did to the saves in that time is lost. Past the trial a
# crash is restarted as any other.
#
# **Starport settings before the first start** ([SERVE_STARPORT_JSON]):
# with STARPORT_JSON=<file>, a server whose app directory has no
# starport.json gets a copy of the file there before it starts. That
# directory is apps/<fp>.<name> for an Aitta app, which is known only once
# the app is installed. A starport.json already there (the admin's, or an
# earlier copy) is never overwritten.
#
# Each server is a game, a port and a user directory, which holds its
# saves and accounts. Every version uses it (-D), and it can be one a
# server used before. Each server has its own: two given one directory
# would share saves and accounts, and the script refuses to start. The
# servers all run the same release. The rest is under BUILDAT_SERVE_DIR
# (default ~/buildat-serve):
#   versions/<archive>/     each release, unpacked
#   current                 the version running
#   server-<game>-<port>.log  a server's output, also on the terminal with
#                           [<game>:<port>] before each line
# **A new release** ([SERVE_UPDATE_SMOOTH]) is downloaded and unpacked,
# and each server's app compiled on it (--compile-only) while the old one
# serves. A compile that fails keeps every server on the old version, and
# that release is not tried again; a newer one is. Its directory is deleted
# ([SERVE_REJECTED_KEEP]), the running version and the one before stay; this
# script started again downloads it once more, which is the retry after a cause
# that passed. **A download that fails** ([SERVE_INSTALL_BACKOFF]), or an
# archive that does not unpack or has no server, is tried again after
# POLL_SECONDS, then twice that, up to an hour, as the log says; a different
# archive or a success starts it over. **The restart waits
# for nobody to be on** ([SERVE_UPDATE_POLITE]): every server's /health
# says 0 players, or UPDATE_MAX_WAIT seconds (1800) have passed since the
# release compiled. A minute before that, whoever is on is told
# ("<user dir>/apps/<game>/notice", which the server shows every client),
# and a server listed on a Starport is listed as updating. Then one
# server at a time: <user dir>/apps/<game>/shutdown_reason written ("updating to X"),
# which the server tells its clients as it goes (they wait and rejoin),
# stopped with SIGTERM (a game saves on it), started on the new version,
# a stand-in on its port meanwhile, and the next once it is listening.
# **The admins told and choosing** ([SERVE_UPDATE_ADMIN]; user, 2026-11-15:
# "usually I then don't notice the release went out"): by files in the
# same app directory, read on every pass (5 s). While a release, or an
# Aitta app's new version, waits, update_ready says what ("Buildat 0.7.105"),
# and the server tells its admins on "<it> is ready: Update now in the Server
# window, or by itself when nobody is on, ..." (its Updates page, which the
# server shows only when this script runs it: BUILDAT_SERVE_UPDATES). Update now there writes update_now, and
# the restart follows as above, a minute after the warning. The page's
# Updates setting, update_policy: quiet_5, quiet_30, quiet_120 ("when nobody
# is on, at most N min"), at_once (the warning at once) or quiet_or_manual
# (when nobody is on or by Update now, never forced); none, UPDATE_MAX_WAIT.
# A server's game writes there: a file is read through no link, and only
# those values count. simplified: with more than one server, the latest of
# their times. The script never replaces itself: a newer one is the host's
# to install.
# A server that exits is started again by itself. Every version but
# the running one and the one before it is deleted. A server that exits with
# status 20 is a game's own restart (apps/vanilla switching its world), and
# is started again at once; meanwhile a stand-in on its port answers a
# browser with a page that says so and reloads itself, until the server
# says it is listening (they share the port: BUILDAT_SHARE_PORT=1).
#
# **The box** ([PROCESS_SANDBOX], 0.5.67 and newer): each server confines
# itself, and refuses to start on a kernel without Landlock unless given
# --unconfined. A boxed server connects out only to ports 80, 443, 465,
# 587, 29500 and 29595; a Starport that lists servers on other ports is
# given more by a file in its user directory, <user dir>/connect_ports,
# one line: "any", or a list such as "8080,30000" -- or as a server option,
# "--connect-ports any".
#
# **A rollback** is by hand, with this script stopped: run the version
# before from its directory,
#   cd ~/buildat-serve/versions/<the one before>
#   bin/buildat_server -m apps/<app> -P <port> -D <user dir>
# for each server. To a release from before apps were called apps
# (0.5.57 and older), it is -m games/<app>, and <user dir>/apps is moved
# back to <user dir>/games first: a newer server moved it on its start.
# Started again, this script goes back to the newest release. A game whose
# saves carry a schema version (the floorplanner) refuses a save that a
# newer version wrote.
#
# **Compiled modules from a build host** ([SERVE_BUILDS]): with
# BUILDS_URL, before each compile -- a new release's, a new Aitta
# version's -- the host is asked (GET, release=<the release's directory
# name>, app=<game>, and for an Aitta app aitta=<AITTA> and
# version=<its version>) for the app's compiled modules: 200 is a tar of
# them (regular files at its top, *.so and *.so.hash), unpacked into the
# release's cache under apps/<app>/rccpp_build, and the compile that
# follows finds them current; 202 is "building", asked again in
# BUILDS_POLL seconds (30) or its Retry-After; 422 is a failed build, its
# body the log, taken as a failed compile; 404 is none offered, and it is
# compiled here, as it is after BUILDS_MAX_WAIT seconds (7200) without an
# answer. The waiting keeps the servers watched; with nothing running yet,
# each port's stand-in says what is building. The tar is code the servers
# load: BUILDS_URL is https, or http to a loopback or private address.
# A server given --unconfined builds into the shared cache and asks
# nothing. simplified: a server option -C (its cache elsewhere) is not
# followed; BUILDAT_CACHE_PATH is.
#
# **An Aitta's C++ SDK** ([AITTA_KIT_IN_RELEASE]): a release's aitta_sdk/
# (in its web-precompiled archive) is named in each server's
# BUILDAT_AITTA_CPP_SDK (else it is left as it was), so an Aitta started here builds C++ packages for
# the page with the SDK of the version it runs; it needs the emsdk
# doc/aitta.txt names at $EMSDK, else ~/emsdk.
#
# **The alpha channel** ([ALPHA_BUILDS]): by default this follows GitHub's
# latest release, which is never a prerelease; an alpha is not run. With
# CHANNEL=alpha, for a playtest server, it follows the newest v*-alpha.N
# release instead and never a stable one. A version under BUILDAT_SERVE_DIR
# of the other channel is not started. Give an alpha server a user directory
# of its own: alphas keep no compatibility (doc/compatibility.txt).
#
# Environment: AITTA (above), CHANNEL (above), POLL_SECONDS (300),
# UPDATE_MAX_WAIT (1800), UPDATE_WARNING (60: the warning's seconds, for a
# check), GITHUB_REPO (celeron55/buildat),
# GITHUB_TOKEN (optional; unauthenticated, GitHub allows 60 asks an hour),
# RELEASES_URL (what GitHub is asked, instead: a list of releases or one, a
# check serves its own), BUILDS_URL, BUILDS_POLL and BUILDS_MAX_WAIT (above).
# Needs bash, curl and tar; python3 for the stand-in, which is skipped
# without it.
set -u

usage(){
	grep '^#   util/\|^#           \[' "$0" | sed 's/^# *//' >&2
	exit 2
}
# The servers, by index: game, port, user directory, and their options as
# lines
games=() ids=() ports=() users=() opts=()
while [ $# -gt 0 ]; do
	[ $# -lt 3 ] && usage
	games+=("$1")
	# Its files here; under <user dir> and the cache, app_id's name
	ids+=("${1/\//.}")
	ports+=("$2")
	mkdir -p "$3" || exit 1
	u=$(cd "$3" && pwd -P)
	for j in "${!users[@]}"; do
		if [ "${users[$j]}" = "$u" ]; then
			echo "${games[$j]} on port ${ports[$j]} and $1 on port $2 are" \
				"given the same user directory, $u; each needs its own" >&2
			exit 2
		fi
	done
	users+=("$u")
	shift 3
	o=""
	while [ $# -gt 0 ] && [ "$1" != "--" ]; do
		o+="$1"$'\n'
		shift
	done
	opts+=("$o")
	[ $# -gt 0 ] && shift
done
[ ${#games[@]} -eq 0 ] && usage

# An Aitta app's directory: its newest version installed, or nothing.
# [AITTA_KEY_IDENTITY] installed/<fp>/<name>/, fp its key's: the one whose
# manifest's author is the game's (two keys' are refused, which is which
# not said)
aitta_dir(){
	local a=${games[$1]%%/*} n=${games[$1]#*/} d v found=
	for d in "${users[$1]}"/installed/*/"$n"; do
		[ -d "$d" ] || continue
		# Its versions are directories
		v=$(cd "$d" 2>/dev/null && ls -1d -- */ | tr -d / |
			grep -vxF -- "${app_bad[$1]:-}" | sort -V | tail -n 1)
		[ -n "$v" ] || continue
		python3 -I -c 'import json, sys
sys.exit(json.load(open(sys.argv[1])).get("author") != sys.argv[2])' \
			"$d/$v/meta.json" "$a" 2>/dev/null || continue
		if [ -n "$found" ]; then
			echo "${games[$1]} is installed by two keys in ${users[$1]}" >&2
			return 1
		fi
		found="$d/$v"
	done
	[ -n "$found" ] && echo "$found"
}
for i in "${!games[@]}"; do
	case ${games[$i]} in */*) ;; *) continue ;; esac
	if [ -z "${AITTA:-}" ] && [ -z "$(aitta_dir "$i")" ]; then
		echo "${games[$i]} is not installed in ${users[$i]}; in a Buildat" \
			"release's directory:" >&2
		echo "  bin/buildat aitta install <Aitta> ${games[$i]} ${users[$i]}" >&2
		echo "or set AITTA=<the Aitta's address> to install it here" >&2
		exit 2
	fi
done

if [ -n "${STARPORT_JSON:-}" ] && ! [ -f "$STARPORT_JSON" -a -r "$STARPORT_JSON" ]; then
	echo "STARPORT_JSON=$STARPORT_JSON is not a readable file" >&2
	exit 2
fi

base=${BUILDAT_SERVE_DIR:-$HOME/buildat-serve}
poll=${POLL_SECONDS:-300}
max_wait=${UPDATE_MAX_WAIT:-1800}
warn_s=${UPDATE_WARNING:-60}
repo=${GITHUB_REPO:-celeron55/buildat}
channel=${CHANNEL:-stable}
case $channel in
stable) releases_url=${RELEASES_URL:-https://api.github.com/repos/$repo/releases/latest} ;;
# The list, as "latest" skips prereleases. simplified: its newest 100, which
# a pruned channel's five alphas are in unless 95 releases came after them
alpha) releases_url=${RELEASES_URL:-https://api.github.com/repos/$repo/releases?per_page=100} ;;
*) echo "CHANNEL is stable or alpha, not $channel" >&2; exit 2 ;;
esac
asset_re='linux-x86_64-web-precompiled\.tar\.gz'
builds_poll=${BUILDS_POLL:-30}
builds_max_wait=${BUILDS_MAX_WAIT:-7200}
if [ -n "${BUILDS_URL:-}" ]; then
	# The host alone, and a private one only as an address: a name such as
	# 127.evil.com resolves anywhere ([SEC_RUN5_LEFTOVERS])
	builds_host=name
	case $BUILDS_URL in
	https://*) builds_host=localhost ;;
	http://\[::1\]*) builds_host=localhost ;;
	http://*)
		builds_host=${BUILDS_URL#http://}
		builds_host=${builds_host%%[:/]*}
		case $builds_host in localhost) ;; *[!0-9.]*) builds_host=name ;; esac ;;
	esac
	case $builds_host in
	localhost|127.*|10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) ;;
	*)
		echo "BUILDS_URL is https, or http to a loopback or private address:" \
			"what it answers is code the servers load" >&2
		exit 2 ;;
	esac
fi

mkdir -p "$base/versions"
cd "$base" || exit 1
# [SERVE_UPDATE_ADMIN] Nothing waits yet: what a run before left goes
# (every app's: app_id() is not defined yet, and an Aitta app's directory
# is its key's; only this script writes these)
for i in "${!games[@]}"; do
	rm -f "${users[$i]}"/apps/*/update_ready "${users[$i]}"/apps/*/update_now
done

say(){ echo "[serve $(date '+%F %T')] $*"; }

# The lines (archives, versions) of this channel: an archive's name carries
# its version
of_channel(){
	if [ "$channel" = alpha ]; then
		grep -- '-alpha\.'
	else
		grep -v -- '-alpha\.'
	fi
}

# The newest release's archive URL on this channel, or nothing. Stable: the
# one release GitHub calls latest, or the first of a list, which comes newest
# first; one still being built has no archive yet. Alpha: by version, not
# GitHub's order. sort -V reads alpha.10 as above alpha.9, and the URLs differ
# first at the version (their tag's or their file's).
latest_url(){
	local auth=() urls
	[ -n "${GITHUB_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
	urls=$(curl -fsSL --max-time 60 "${auth[@]}" \
			"$releases_url" |
		grep -o '"browser_download_url": *"[^"]*"' |
		sed 's/.*"\(http[^"]*\)"$/\1/' |
		grep -E "$asset_re" | of_channel)
	if [ "$channel" = alpha ]; then
		printf '%s\n' "$urls" | sort -V | tail -n 1
	else
		printf '%s\n' "$urls" | head -n 1
	fi
}

# An archive's name as its version: buildat-<version>-<hash>-linux-..., and
# an alpha's version has a - of its own
release_version(){
	local v=${1#buildat-}
	v=${v%%-linux*}
	[[ $v =~ -([0-9a-f]+|unknown)$ ]] && v=${v%-*}
	echo "$v"
}

# Downloads and unpacks a release into versions/<name>; its name, or
# nothing when it could not
install(){
	local url=$1
	local name
	name=$(basename "$url" .tar.gz)
	if [ -x "versions/$name/bin/buildat_server" ]; then
		echo "$name"
		return
	fi
	local tmp="versions/.download-$name"
	rm -rf "$tmp" "$tmp.tar.gz"
	say "downloading $name" >&2
	if ! curl -fL --retry 3 --max-time 1800 -o "$tmp.tar.gz" "$url" >&2; then
		say "download failed" >&2
		rm -f "$tmp.tar.gz"
		return
	fi
	mkdir -p "$tmp"
	if ! tar -C "$tmp" -xzf "$tmp.tar.gz"; then
		say "the archive would not unpack" >&2
		rm -rf "$tmp" "$tmp.tar.gz"
		return
	fi
	rm -f "$tmp.tar.gz"
	# The archive has one directory at the top
	local top
	top=$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -n 1)
	if [ -z "$top" ] || [ ! -x "$top/bin/buildat_server" ]; then
		say "no bin/buildat_server in the archive" >&2
		rm -rf "$tmp"
		return
	fi
	rm -rf "versions/$name"
	mv "$top" "versions/$name"
	rm -rf "$tmp"
	echo "$name"
}

# Every version but the current one and the newest other, which is kept
# for a rollback
prune(){
	local keep_prev
	keep_prev=$(ls -1 versions | grep -v '^\.' | grep -vx "$current" |
			sort -V | tail -n 1)
	local v
	for v in $(ls -1 versions | grep -v '^\.'); do
		if [ "$v" != "$current" ] && [ "$v" != "$keep_prev" ]; then
			say "deleting the old version $v"
			rm -rf "versions/$v"
		fi
	done
}

# The servers' process ids, by index; a version a server would not start
# on is not tried again until another comes
pids=() broken=()
# An Aitta app's new version installed and compiled, waiting as a release
# does, by index: its directory
app_new=()
# A release some server's app would not compile on: not tried again
bad_release=""
# [SERVE_INSTALL_BACKOFF] The archive that would not install, its wait, and
# when it is tried next. In memory only: a restart tries it at once
install_failed="" install_wait=0 install_next=0
# A release compiled and waiting for a quiet moment: its name, when it
# was ready, and when whoever was on was warned
pending="" pending_at=0 warned_at=0
# [SERVE_UPDATE_ADMIN] By index: when its admin asked to update now, and
# what its update_ready says; whether the default wait's end was logged
asked_at=() ready_said=() held_said=""
# [SERVE_BUILDS] A new release being built, and by index the servers whose
# app is compiled on it; an Aitta app's new version being built, by index;
# the build host's asks running, by their result file
building="" built=() app_building=() building_kept=""
declare -A build_jobs=()
# [SERVE_APP_ON_NEW_RELEASE] By index: the release that has asked for the
# newest of an Aitta app, and the version it installed, until the switch
app_asked=() app_fresh=()
# [SERVE_SAVES_ON_UPDATE] By index: the versions that failed their trial, one a
# line; when the trial began, and the version to go back to
app_bad=() trial_since=() trial_from=()
trial_seconds=${APP_TRIAL_SECONDS:-300}
# A restarting server's stand-in, by index: its pid, and the log line
# the server's own "Listening at" is to come after
standins=() standin_from=()

# **The port answered while a server restarts** (user, 2026-10-01: a
# browser that came during a world switch got no page at all): a 503
# page that reloads every 3 s, for anything that connects; a native
# client gets it as well and drops it, as it would a refused connection.
# It shares the port with the server (SO_REUSEPORT, which the server
# sets under BUILDAT_SHARE_PORT=1), so neither waits for the other.
# simplified: one connection at a time, each given up after 2 s
STANDIN_PY='
import html, socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
s.bind(("", int(sys.argv[1])))
s.listen(16)
body = (b"<!doctype html><meta charset=utf-8><meta http-equiv=refresh "
	b"content=3><meta name=viewport content=\"width=device-width\">"
	b"<title>Buildat</title><body style=\"background:#202020;color:#ddd;"
	b"font:16px sans-serif;text-align:center;padding-top:30vh\">The "
	b"server is restarting. This page reloads by itself.</body>")
if len(sys.argv) > 2:
	body = body.replace(b"The server is restarting. This page reloads by itself.",
		html.escape(sys.argv[2]).encode())
head = (b"HTTP/1.1 503 Service Unavailable\r\nContent-Type: text/html; "
	b"charset=utf-8\r\nRetry-After: 3\r\nCache-Control: no-store\r\n"
	b"Content-Length: %d\r\nConnection: close\r\n\r\n" % len(body))
while True:
	c, _ = s.accept()
	c.settimeout(2)
	try:
		c.recv(8192)
		c.sendall(head + body)
	except OSError:
		pass
	c.close()
'

standin_start(){ # i [the page's text]
	local i=$1
	command -v python3 >/dev/null || return
	python3 -c "$STANDIN_PY" "${ports[$i]}" ${2:+"$2"} 2>/dev/null &
	standins[$i]=$!
	standin_from[$i]=$(wc -l 2>/dev/null < "$base/server-${ids[$i]}-${ports[$i]}.log" || echo 0)
	say "a stand-in answers on port ${ports[$i]} until ${games[$i]} is back"
}

standin_stop(){
	local i=$1 pid=${standins[$1]:-}
	standin_build[$i]=""
	[ -z "$pid" ] && return
	kill "$pid" 2>/dev/null
	wait "$pid" 2>/dev/null
	standins[$i]=""
}
# By index: the stand-in says a build is waited for, with nothing running
standin_build=()

# Gone once the server is listening, or has exited again: its log since
# the stand-in came
standin_check(){
	local i=$1
	[ -z "${standins[$i]:-}" ] || [ -n "${withdrawn[$i]:-}" ] ||
		[ -n "${standin_build[$i]:-}" ] && return
	if tail -n +"$((standin_from[$i] + 1))" \
			"$base/server-${ids[$i]}-${ports[$i]}.log" 2>/dev/null |
			grep -q "Listening at\|Failed to bind" ||
			! kill -0 "${pids[$i]:-0}" 2>/dev/null; then
		standin_stop "$i"
		say "the stand-in on port ${ports[$i]} is gone"
	fi
}

# The app's directory for server i on version v: the release's apps/<game>
# (games/ before apps were called apps), or an Aitta app's newest installed,
# installed first where AITTA is set and it is not; nothing when there is
# none
app_path(){
	local i=$1 dir="$base/versions/$2"
	case ${games[$i]} in
	*/*)
		local a
		a=$(aitta_dir "$i")
		if [ -z "$a" ] && [ -n "${AITTA:-}" ]; then
			say "installing ${games[$i]} from $AITTA" >&2
			"$dir/bin/buildat" aitta install "$AITTA" "${games[$i]}" \
					"${users[$i]}" >&2
			a=$(aitta_dir "$i")
		fi
		echo "$a"
		;;
	*)
		local apps=apps
		[ -d "$dir/apps" ] || apps=games
		[ -d "$dir/$apps/${games[$i]}" ] && echo "$dir/$apps/${games[$i]}"
		;;
	esac
}

# The Aitta app's directory each server runs, by index
running=()

# [SERVE_SAVES_ON_UPDATE] The version of server i's app that last outlasted its
# trial, and where it is kept
app_last_file(){ echo "$base/app_version-${ids[$1]}-${ports[$1]}"; }
app_last(){ cat "$(app_last_file "$1")" 2>/dev/null; }

# What the server calls app i, under apps/ and cache/apps/: a game its name, an
# Aitta app <who>.<name> of <dir>/installed/<who>/<name>/<version> (<who> the
# key's fingerprint, not the author ids[] has) -- the app given, else the one it
# runs, else the one installed
app_id(){ # i [app]
	case ${games[$1]} in
	*/*)
		local a=${2:-${running[$1]:-}}
		[ -n "$a" ] || a=$(aitta_dir "$1")
		[ -n "$a" ] || { echo "${ids[$1]}"; return; }
		a=${a%/*}
		echo "$(basename "${a%/*}").${a##*/}"
		;;
	*) echo "${ids[$1]}" ;;
	esac
}

# Server i's saves when it runs app
app_saves_dir(){ # i app
	echo "${users[$1]}/apps/$(app_id "$1" "$2")/saves"
}

# Before server i, stopped, starts app: its first start of that version copies
# saves/ (-a: a link the app put there stays a link) and begins the trial. False
# when the copy failed. The copy is made once for a version, so a script started
# again in a trial keeps the saves from before it.
app_saves_copy(){ # i app
	local i=$1 v=${2##*/} last saves keep
	keep="$base/saves_before/${ids[$i]}-${ports[$i]}"
	saves=$(app_saves_dir "$i" "$2")
	last=$(app_last "$i")
	[ "$last" = "$v" ] && return 0
	if { [ -d "$saves" ] || [ -L "$saves" ]; } &&
			[ "$(cat "$keep/for" 2>/dev/null)" != "$v" ]; then
		say "copying ${games[$i]}'s saves before its first start of $v"
		rm -rf "$keep.new"
		mkdir -p "$keep.new"
		if ! cp -a "$saves" "$keep.new/saves" ||
				! echo "$v" > "$keep.new/for"; then
			say "warning: could not copy $saves to $keep.new"
			rm -rf "$keep.new"
			return 1
		fi
		rm -rf "$keep"
		mv "$keep.new" "$keep"
	fi
	if [ -z "$last" ]; then
		# Nothing known to go back to: this one is what runs
		echo "$v" > "$(app_last_file "$i")"
	else
		trial_since[$i]=$(date +%s)
		trial_from[$i]=$last
	fi
}

# A version that has outlasted its trial is the one to go back to from now on
app_trial_tick(){ # i
	local i=$1
	[ -n "${trial_since[$i]:-}" ] || return
	[ $(($(date +%s) - ${trial_since[$i]})) -ge "$trial_seconds" ] || return
	say "${games[$i]} ${running[$i]##*/} stayed up for $trial_seconds s"
	echo "${running[$i]##*/}" > "$(app_last_file "$i")"
	trial_since[$i]=""
}

# Server i's app failed in its trial: back to the version before, with the saves
# from before. With that version gone it runs on, restarted as any other.
app_go_back(){ # i
	local i=$1 v=${running[$1]##*/} from=${trial_from[$1]}
	local saves
	saves=$(app_saves_dir "$i" "${running[$i]}")
	local keep="$base/saves_before/${ids[$i]}-${ports[$i]}"
	trial_since[$i]=""
	if [ ! -d "${running[$i]%/*}/$from" ]; then
		say "warning: ${games[$i]} $v failed in its trial, and $from is gone"
		return
	fi
	say "${games[$i]} $v failed in its trial; going back to $from"
	if [ "$(cat "$keep/for" 2>/dev/null)" = "$v" ]; then
		# Copied first: the saves are not touched unless the copy is whole
		rm -rf "$keep.back"
		if cp -a "$keep/saves" "$keep.back"; then
			rm -rf "$saves"
			mv "$keep.back" "$saves"
		else
			say "warning: could not restore $saves from $keep; they stay as $v left them"
			rm -rf "$keep.back"
		fi
	fi
	app_bad[$i]+="$v"$'\n'
}

start(){
	local i=$1 game=${games[$1]} id=${ids[$1]} port=${ports[$1]}
	local dir="$base/versions/$current" app
	app=$(app_path "$i" "$current")
	# A version a release on its way installed is for that release: it may not
	# run on this one
	[ -n "$app" ] && [ "$app" = "${app_fresh[$i]:-}" ] && [ -n "${running[$i]:-}" ] &&
		app=${running[$i]}
	if [ -z "$app" ]; then
		say "$current has no $game"
		broken[$i]=$current
		return 1
	fi
	local move=()
	case $game in
	*/*)
		if ! app_saves_copy "$i" "$app"; then
			local last
			last=$(app_last "$i")
			if [ -z "$last" ] || [ "${app##*/}" = "$last" ]; then
				broken[$i]=$current
				return 1
			fi
			say "staying on $game $last"
			app_bad[$i]+="${app##*/}"$'\n'
			app=$(aitta_dir "$i")
		fi
		# simplified: a -u in the server's options replaces this one; merging
		# the two is the upgrade if a served app ever needs a launch
		move=(-u "aitta_move_saves=1")
		;;
	esac
	local args=()
	[ -n "${opts[$i]}" ] && mapfile -t args <<< "${opts[$i]%$'\n'}"
	say "starting $game on port $port on $current, user ${users[$i]}"
	echo "$current" > "$base/current"
	running[$i]=$app
	# [SERVE_STARPORT_JSON] STARPORT_JSON=<file>: the app's Starport settings
	# while its directory (app_id, known only now for an Aitta app) has none;
	# never over the admin's. Nothing there, a link included: the app may
	# have put one in its own directory
	if [ -n "${STARPORT_JSON:-}" ]; then
		local sp="${users[$i]}/apps/$(app_id "$i")/starport.json"
		[ -e "$sp" ] || [ -L "$sp" ] || { mkdir -p "${sp%/*}" &&
			cp "$STARPORT_JSON" "$sp" && say "wrote $sp from STARPORT_JSON"; } ||
			say "could not write $sp"
	fi
	# [AITTA_KIT_IN_RELEASE] The version's own SDK for an Aitta's C++
	# servers for the page, where it has one
	(cd "$dir" || exit 1
		[ -f aitta_sdk/sdk.json ] && export BUILDAT_AITTA_CPP_SDK=$dir/aitta_sdk
		BUILDAT_SHARE_PORT=1 BUILDAT_SERVE_UPDATES=$max_wait exec bin/buildat_server \
			-m "$app" -P "$port" \
			-D "${users[$i]}" "${move[@]}" "${args[@]}") \
			> >(sed -u "s/^/[$id:$port] /" |
				tee -a "$base/server-$id-$port.log") 2>&1 &
	pids[$i]=$!
}

stop(){
	local i=$1 pid=${pids[$1]:-}
	[ -z "$pid" ] && return
	if kill -0 "$pid" 2>/dev/null; then
		say "stopping ${games[$i]} on port ${ports[$i]}"
		kill -TERM "$pid" 2>/dev/null
		local n
		for n in $(seq 60); do
			kill -0 "$pid" 2>/dev/null || break
			sleep 0.5
		done
		if kill -0 "$pid" 2>/dev/null; then
			say "${games[$i]} did not stop in 30 s; killing it"
			kill -KILL "$pid" 2>/dev/null
		fi
	fi
	wait "$pid" 2>/dev/null
	pids[$i]=""
}

# The new version's compile of server i's app, with its options, while
# the old one serves: the modules land in the version's own cache, which
# the start then finds. True when it compiled.
compile(){
	local i=$1 game=${games[$1]} id=${ids[$1]} port=${ports[$1]} v=$2 app
	local args=()
	[ -n "${opts[$i]}" ] && mapfile -t args <<< "${opts[$i]%$'\n'}"
	app=$(app_path "$i" "$v")
	[ -z "$app" ] && return 1
	say "compiling $game on $v"
	(cd "$base/versions/$v" && exec bin/buildat_server -m "$app" \
			-P "$port" -D "${users[$i]}" "${args[@]}" --compile-only) 2>&1 |
		sed -u "s/^/[$id:$port compile] /" |
		tee -a "$base/server-$id-$port.log"
	return "${PIPESTATUS[0]}"
}

# [SERVE_BUILDS] Server i's app's modules on release $2 (Aitta version
# $3) from the build host, into the file $4: its last line ready, failed
# or local (compile here). Run in the background.
builds_ask(){ # i release version result
	local i=$1 rel=$2 ver=$3 out=$4 first said="" code wait
	local what="${games[$i]}${ver:+ $ver} on $rel"
	local dest="${BUILDAT_CACHE_PATH:-$base/versions/$rel/cache}/apps/$(app_id "$i")/rccpp_build"
	local q=(--data-urlencode "release=$rel" --data-urlencode "app=${games[$i]}")
	[ -n "$ver" ] && q+=(--data-urlencode "aitta=$AITTA" --data-urlencode "version=$ver")
	first=$(date +%s)
	while true; do
		code=$(curl -sS --max-time 600 --max-filesize 67108864 -o "$out.body" \
			-D "$out.head" -w '%{http_code}' --get "${q[@]}" "$BUILDS_URL" 2>/dev/null)
		wait=$builds_poll
		case $code in
		200)
			if builds_unpack "$out.body" "$dest"; then
				say "asked BUILDS_URL for $what: ready"
				echo ready > "$out.tmp"
			else
				say "asked BUILDS_URL for $what: failed (not a tar of modules)"
				echo failed > "$out.tmp"
			fi
			break ;;
		202)
			[ -z "$said" ] && say "asked BUILDS_URL for $what: building"
			said=1
			local ra
			ra=$(grep -i '^retry-after:' "$out.head" | tr -dc '0-9' | head -c 5)
			[ -n "$ra" ] && [ "$ra" -ge 1 ] && wait=$ra ;;
		422)
			say "asked BUILDS_URL for $what: failed"
			head -c 65536 "$out.body" | sed "s/^/[build ${ids[$i]}] /"
			echo failed > "$out.tmp"
			break ;;
		404)
			say "asked BUILDS_URL for $what: none offered; compiling here"
			echo local > "$out.tmp"
			break ;;
		esac
		if [ $(($(date +%s) + wait - first)) -gt "$builds_max_wait" ]; then
			say "asked BUILDS_URL for $what: no answer for $builds_max_wait s;" \
				"compiling here"
			echo local > "$out.tmp"
			break
		fi
		sleep "$wait"
	done
	rm -f "$out.body" "$out.head"
	mv "$out.tmp" "$out"
}

# A build host's tar into dir: only regular files at its top named as a
# module or its hash, or nothing is taken
builds_unpack(){ # tar dir
	local names types tmp
	names=$(tar -tf "$1" 2>/dev/null) || return 1
	types=$(tar -tvf "$1" 2>/dev/null | cut -c1 | sort -u)
	[ -z "$names" ] && return 0
	[ "$types" = "-" ] || return 1
	printf '%s\n' "$names" | grep -qvE '^[A-Za-z0-9._-]+\.so(\.hash)?$' && return 1
	mkdir -p "$2" || return 1
	tmp=$(mktemp -d "$2/.unpack.XXXXXX") || return 1
	if ! tar -C "$tmp" --no-same-owner -xf "$1"; then
		rm -rf "$tmp"
		return 1
	fi
	# Current under this box's compiler too (state.cpp, build_current)
	sed -i 2d "$tmp"/*.hash 2>/dev/null || true
	mv -f "$tmp"/* "$2"/ && rm -rf "$tmp"
}

# Whether server i's app on release $2 (Aitta version $3) may be compiled
# now: 0 yes (no build host, or its answer is in), 1 the build failed, 2
# still waiting -- the ask started in the background the first time
prepare(){ # i release version
	local i=$1 f r
	[ -z "${BUILDS_URL:-}" ] && return 0
	printf '%s' "${opts[$i]}" | grep -qx -- --unconfined && return 0
	f="$base/builds/${ids[$i]}~$2~${3:-release}"
	if [ -f "$f" ]; then
		r=$(tail -n 1 "$f")
		rm -f "$f"
		unset "build_jobs[$f]"
		[ "$r" = failed ] && return 1
		return 0
	fi
	if [ -z "${build_jobs[$f]:-}" ]; then
		mkdir -p "$base/builds"
		builds_ask "$i" "$2" "$3" "$f" &
		build_jobs[$f]=$!
	fi
	return 2
}

# [SERVE_APP_ON_NEW_RELEASE] Server i's Aitta app's newest listed version,
# installed by the release being built, which compiles it next. Its own
# bin/buildat: the running one's install may be what is broken, and
# follow_aitta leaves the app alone meanwhile. What the server ran stays what it
# runs, so that a restart before the switch finds it. A version follow_aitta had
# waiting is the release's now: its compile on the old release failing would
# remove it. A failed install: said, and on with what is there.
app_for_release(){ # i
	local i=$1 before after
	case ${games[$i]} in */*) ;; *) return ;; esac
	[ -n "${AITTA:-}" ] && [ "${app_asked[$i]:-}" != "$building" ] || return
	app_asked[$i]=$building
	app_building[$i]="" app_new[$i]=""
	before=$(aitta_dir "$i")
	say "installing ${games[$i]}'s newest from $AITTA for $building"
	"versions/$building/bin/buildat" aitta install "$AITTA" "${games[$i]}" \
			"${users[$i]}" > /dev/null ||
		say "warning: $building could not install ${games[$i]} from $AITTA;" \
			"going on with ${before:-nothing}"
	after=$(aitta_dir "$i")
	[ -n "$after" ] && [ "$after" != "$before" ] || return
	app_fresh[$i]=$after
	[ -z "${running[$i]:-}" ] && running[$i]=$before
	say "${games[$i]} ${after##*/} installed for $building; the server stays on" \
		"${before:+${before##*/} }until the switch"
}

# [SERVE_REJECTED_KEEP] The release being built, refused: what it fetched goes.
# Its build host's asks are stopped first, or one unpacks into its directory
# after it. bad_release is not saved: a restart downloading it once more is the
# retry after a cause that passed.
reject_building(){
	local i f
	bad_release=$building
	for f in "${!build_jobs[@]}"; do
		case $f in *~"$building"~*)
			kill "${build_jobs[$f]}" 2>/dev/null
			wait "${build_jobs[$f]}" 2>/dev/null
			unset "build_jobs[$f]"
			rm -f "$f" "$f.tmp" "$f.body" "$f.head" ;;
		esac
	done
	for i in "${!games[@]}"; do
		if [ -n "${app_fresh[$i]:-}" ]; then
			say "${games[$i]} ${app_fresh[$i]##*/} removed with $building"
			rm -rf "${app_fresh[$i]}"
		fi
		[ -n "${standin_build[$i]:-}" ] && standin_stop "$i"
	done
	app_fresh=() app_asked=()
	# Never the version running, nor one that was here before (the one kept
	# for a rollback, which the latest moved back to)
	[ "$building" != "$current" ] && [ -z "$building_kept" ] && rm -rf "versions/$building"
	building="" built=()
}

# The release being built onto every server: each once its modules are in
# (or at once without a build host); every one compiled makes it pending
build_release(){
	local i r v ver
	v=$(release_version "$building")
	for i in "${!games[@]}"; do
		[ -n "${built[$i]:-}" ] && continue
		app_for_release "$i"
		# An Aitta app's ask says its version, installed first if it is
		# not: without one the host took it for a release app it does
		# not know ([BUILDS_AITTA_ASK])
		ver=""
		case ${games[$i]} in */*) ver=$(app_path "$i" "$building"); ver=${ver##*/} ;; esac
		# [SERVE_LEFTOVERS] Nothing installed and the Aitta not answering is
		# not the release's fault: asked again at the next check
		if [ -z "$ver" ] && [[ ${games[$i]} = */* ]]; then
			say "${games[$i]} could not be installed for $building; trying again" \
				"at the next check"
			app_asked=() building="" built=()
			return
		fi
		prepare "$i" "$building" "$ver"
		r=$?
		if [ "$r" = 2 ]; then
			[ -z "$current" ] && [ -z "${standins[$i]:-}" ] &&
				standin_start "$i" "Building ${games[$i]} for $v; this page reloads itself." &&
				standin_build[$i]=1
			continue
		fi
		if [ "$r" = 0 ] && compile "$i" "$building"; then
			built[$i]=1
			continue
		fi
		say "${games[$i]} does not compile on $building; staying on" \
			"${current:-nothing} until a newer release"
		reject_building
		return
	done
	[ "${#built[@]}" = "${#games[@]}" ] || return
	say "$building is ready; updating once nobody is on, or as the" \
		"servers' Updates settings say ($max_wait s at the latest by default)"
	pending=$building
	building="" built=()
	[ "$pending_at" = 0 ] && pending_at=$(date +%s)
	# Nothing running yet: at once
	[ -z "$current" ] && update
}

# Each Aitta app's new version being built: compiled on the running
# release once its modules are in, then waiting as a release does.
# simplified: a server that exits meanwhile starts on the newest installed,
# this one, compiling it at its start
build_aitta(){
	local i d r
	for i in "${!app_building[@]}"; do
		d=${app_building[$i]}
		[ -z "$d" ] && continue
		prepare "$i" "$current" "${d##*/}"
		r=$?
		[ "$r" = 2 ] && continue
		app_building[$i]=""
		if [ "$r" = 0 ] && compile "$i" "$current"; then
			say "${games[$i]} ${d##*/} is ready; updating once nobody is on," \
				"or as the servers' Updates settings say ($max_wait s at the" \
				"latest by default)"
			app_new[$i]=$d
			[ "$pending_at" = 0 ] && pending_at=$(date +%s)
		else
			say "${games[$i]} ${d##*/} does not compile on $current; removed," \
				"staying on ${running[$i]##*/}"
			rm -rf "$d"
		fi
	done
}

# A line into a file in server i's app directory, which its sandboxed app
# writes too: the name removed and made anew with noclobber (O_EXCL), so a
# link the app put there is not followed out of the sandbox
app_note(){ # i file text
	local d
	d="${users[$1]}/apps/$(app_id "$1")"
	local f="$d/$2"
	mkdir -p "$d"
	rm -f "$f"
	( set -o noclobber; printf '%s\n' "$3" > "$f" ) 2>/dev/null ||
		say "could not write $f"
}

# One server onto the current version: told why, stopped, started, and
# waited for until it listens (or exits, or 10 minutes pass)
restart(){
	local i=$1 why=$2
	# [SERVE_LEFTOVERS] Withdrawn stays withdrawn until a newer version is
	# installed: the start would run the newest installed, the withdrawn one
	if [ -n "${withdrawn[$i]:-}" ] &&
			[ "$(basename "$(aitta_dir "$i")")" = "${withdrawn[$i]}" ]; then
		say "${games[$i]} ${withdrawn[$i]} on port ${ports[$i]} stays withdrawn"
		return
	fi
	if [ -n "${pids[$i]:-}" ] && kill -0 "${pids[$i]}" 2>/dev/null; then
		app_note "$i" shutdown_reason "$why"
	fi
	stop "$i"
	standin_stop "$i"
	withdrawn[$i]=""
	# What it was told is over: the new one starts with nothing waiting
	rm -f "${users[$i]}/apps/$(app_id "$i")/shutdown_reason" \
		"${users[$i]}/apps/$(app_id "$i")/update_ready" \
		"${users[$i]}/apps/$(app_id "$i")/update_now"
	ready_said[$i]=""
	local log="$base/server-${ids[$i]}-${ports[$i]}.log" from n
	from=$(wc -l 2>/dev/null < "$log" || echo 0)
	standin_start "$i"
	if start "$i"; then
		# [SERVE_STANDIN_RACE] Looked at often: a native client the stand-in
		# takes fails to join. simplified: for up to 0.1 s after the server's
		# "Listening at" the stand-in still takes some; none would need the
		# server to tell the stand-in itself
		for n in $(seq 6000); do
			tail -n +"$((from + 1))" "$log" 2>/dev/null |
				grep -q "Listening at\|Failed to bind" && break
			kill -0 "${pids[$i]}" 2>/dev/null || break
			sleep 0.1
		done
		[ "$n" = 6000 ] && say "${games[$i]} is not listening after 10 minutes; going on"
	fi
	standin_stop "$i"
}

# Who is on server i, by its /health; 0 when it does not answer
players(){
	local i=$1 tok="${users[$1]}/apps/$(app_id "$1")/health_token.txt" auth=()
	# Not through a link the app put there (dd's nofollow)
	[ -f "$tok" ] && auth=(-H "Authorization: Bearer $(dd if="$tok" \
		iflag=nofollow bs=256 count=1 2>/dev/null | head -n 1 | tr -d '\r')")
	local n
	n=$(curl -s -m 5 "${auth[@]}" "http://127.0.0.1:${ports[$i]}/health" |
		grep -o '"players": *[0-9]*' | grep -o '[0-9]*$')
	echo "${n:-0}"
}

# The pending release onto every server, one at a time; else each Aitta
# app's new version onto its own
update(){
	local old=$current i
	if [ -n "$pending" ]; then
		current=$pending
		app_fresh=() app_asked=()
		local v
		v=$(release_version "$pending")
		for i in "${!games[@]}"; do
			restart "$i" "updating to $v"
		done
	else
		for i in "${!games[@]}"; do
			[ -n "${app_new[$i]:-}" ] &&
				restart "$i" "updating to ${games[$i]} ${app_new[$i]##*/}"
		done
	fi
	app_new=() asked_at=()
	pending="" pending_at=0 warned_at=0 held_said=""
	[ -n "$old" ] && [ "$old" != "$current" ] && prune
}

# [SERVE_UPDATE_ADMIN] Server i's Updates setting, from the file its server
# writes: not through a link the app put there (dd's nofollow), and only a
# value known here; anything else is the default
update_policy(){ # i
	local p
	p=$(dd if="${users[$1]}/apps/$(app_id "$1")/update_policy" iflag=nofollow \
		bs=64 count=1 2>/dev/null | head -n 1 | tr -d '\r')
	case $p in
	quiet_5|quiet_30|quiet_120|at_once|quiet_or_manual) echo "$p" ;;
	*) echo default ;;
	esac
}

# When server i's players may be made to leave for what waits: by its
# setting, or at its admin's Update now
due_at(){ # i
	local d
	case $(update_policy "$1") in
	quiet_5) d=$((pending_at + 300)) ;;
	quiet_30) d=$((pending_at + 1800)) ;;
	quiet_120) d=$((pending_at + 7200)) ;;
	at_once) d=$pending_at ;;
	# Never: the year 2286
	quiet_or_manual) d=9999999999 ;;
	*) d=$((pending_at + max_wait)) ;;
	esac
	[ -n "${asked_at[$1]:-}" ] && [ "${asked_at[$1]}" -lt "$d" ] && d=${asked_at[$1]}
	echo "$d"
}

# Updated once nobody is on, or at the latest when the settings of the
# servers in use say; whoever is on warned warn_s before that
update_when_quiet(){
	local i n on=() now due=0 d what
	now=$(date +%s)
	for i in "${!games[@]}"; do
		# [SERVE_UPDATE_ADMIN] Update now: taken on every pass (rm follows no
		# link), kept while something waits
		if rm "${users[$i]}/apps/$(app_id "$i")/update_now" 2>/dev/null &&
				[ -n "$pending${app_new[*]:-}" ] && [ -z "${asked_at[$i]:-}" ]; then
			asked_at[$i]=$now
			say "${games[$i]} on port ${ports[$i]}: its admin asked to update now"
		fi
		what=""
		[ -n "$pending" ] && what="Buildat $(release_version "$pending")"
		[ -z "$what" ] && [ -n "${app_new[$i]:-}" ] &&
			what="${games[$i]} ${app_new[$i]##*/}"
		if [ "$what" != "${ready_said[$i]:-}" ]; then
			ready_said[$i]=$what
			if [ -n "$what" ]; then
				app_note "$i" update_ready "$what"
			else
				rm -f "${users[$i]}/apps/$(app_id "$i")/update_ready"
			fi
		fi
	done
	[ -z "$pending" ] && [ -z "${app_new[*]:-}" ] && return
	for i in "${!games[@]}"; do
		n=0
		[ -n "${pids[$i]:-}" ] && n=$(players "$i")
		[ "$n" -gt 0 ] || continue
		on+=("$i")
		d=$(due_at "$i")
		[ "$d" -gt "$due" ] && due=$d
	done
	if [ ${#on[@]} = 0 ] ||
			{ [ "$warned_at" != 0 ] && [ "$now" -ge $((warned_at + warn_s)) ]; }; then
		[ ${#on[@]} -gt 0 ] && say "updating with ${#on[@]} server(s) still in use"
		update
		return
	fi
	if [ "$warned_at" = 0 ] && [ "$now" -ge $((due - warn_s)) ]; then
		warned_at=$now
		local v
		v=$(release_version "$pending")
		[ -z "$pending" ] && v="a new version"
		for i in "${on[@]}"; do
			say "warning ${games[$i]} on port ${ports[$i]}: updating to $v in $warn_s s"
			app_note "$i" notice "The server updates to $v in $warn_s s"
			app_note "$i" shutdown_reason "updating to $v"
		done
	elif [ "$warned_at" = 0 ] && [ -z "$held_said" ] &&
			[ "$now" -ge $((pending_at + max_wait)) ]; then
		held_said=1
		say "UPDATE_MAX_WAIT is over; waiting as the Updates settings of the" \
			"servers in use say"
	fi
}

stop_all(){
	local i j
	for j in "${build_jobs[@]}"; do
		kill "$j" 2>/dev/null
	done
	# All told at once, so that they save and go together
	for i in "${!games[@]}"; do
		[ -n "${pids[$i]:-}" ] && kill -TERM "${pids[$i]}" 2>/dev/null
	done
	for i in "${!games[@]}"; do
		stop "$i"
		standin_stop "$i"
	done
}

# [SERVE_DELISTED] Why server i's running release is delisted on the
# Aitta, if it is: "" when listed or when the list cannot be read
delisted_why(){
	local u=$AITTA
	case $u in http://*|https://*) ;; *) u=http://$u ;; esac
	# Exit 1 when the list could not be read: the caller says so and
	# keeps the server running (fail open, user 2026-10-14: an Aitta that
	# is down must not stop every server that follows it)
	local list
	list=$(curl -fsS -m 20 "${u%/}/api/v1/aitta/list" 2>/dev/null) || return 1
	printf '%s' "$list" | python3 -c '
import json, sys
try:
	d = json.load(sys.stdin)
	rows = d.get("delisted", [])
except (ValueError, AttributeError):
	sys.exit(1)
for r in rows:
	if r.get("author") + "/" + r.get("name") == sys.argv[1] and \
			r.get("version") == sys.argv[2]:
		print(r.get("why") or "no reason given")
		break
' "${games[$1]}" "${running[$1]##*/}" 2>/dev/null
}

# Server i's running release withdrawn for malware or CSAM: stopped, a
# stand-in saying so, not started again but by a newer release
withdraw(){ # i why
	local i=$1
	say "${games[$i]} ${running[$i]##*/} on port ${ports[$i]} was delisted by" \
		"$AITTA: $2; stopped until a newer release is listed"
	withdrawn[$i]=${running[$i]##*/}
	app_note "$i" shutdown_reason "withdrawn by its Aitta"
	stop "$i"
	standin_start "$i" "This app was withdrawn by the Aitta it came from ($2)."
}

# By index: the version withdrawn, and the delist already warned of
withdrawn=() delist_said=()

# [AITTA_SERVE] Each Aitta app's newest listed release, installed and
# compiled on the running version; one that does not compile is removed
# again (tried again at the next check)
follow_aitta(){
	local i d why
	for i in "${!games[@]}"; do
		case ${games[$i]} in */*) ;; *) continue ;; esac
		[ -z "${running[$i]:-}" ] && continue
		if [ -z "${withdrawn[$i]:-}" ] && command -v python3 >/dev/null; then
			why=$(delisted_why "$i") ||
				say "could not read $AITTA's list; whether ${games[$i]}" \
					"${running[$i]##*/} was delisted is not known, it runs on"
			case $why in
			"") ;;
			malware*|csam*|"reported for malware"*|"reported for csam"*)
				withdraw "$i" "$why" ;;
			*)
				[ "${delist_said[$i]:-}" = "${running[$i]##*/} $why" ] ||
					say "warning: ${games[$i]} ${running[$i]##*/} is delisted" \
						"by $AITTA: $why; it runs on"
				delist_said[$i]="${running[$i]##*/} $why" ;;
			esac
		fi
		# A release on its way installs and switches to the newest itself
		[ -n "$building$pending" ] && continue
		if ! d=$("$base/versions/$current/bin/buildat" aitta install \
				"$AITTA" "${games[$i]}" "${users[$i]}" 2>/dev/null); then
			say "could not read ${games[$i]}'s releases from $AITTA"
			continue
		fi
		[ -z "$d" ] || [ "$d" = "${running[$i]}" ] ||
			[ "$d" = "${app_new[$i]:-}" ] ||
			[ "$d" = "${app_building[$i]:-}" ] && continue
		# Failed its trial: not again until this script starts again
		grep -qxF -- "${d##*/}" <<< "${app_bad[$i]:-}" && continue
		# Only a newer one: the newest listed is older when the running one
		# was delisted, and the start runs the newest installed anyway
		[ "$(printf '%s\n' "${d##*/}" "${running[$i]##*/}" | sort -V |
			tail -n 1)" = "${d##*/}" ] || continue
		app_building[$i]=$d
	done
	build_aitta
}

trap 'stop_all; say "stopped"; exit 0' INT TERM

# What ran last, else the newest there is
current=""
if [ -f current ] && [ -d "versions/$(cat current)" ] &&
		[ -n "$(of_channel < current)" ]; then
	current=$(cat current)
else
	current=$(ls -1 versions | grep -v '^\.' | of_channel | sort -V | tail -n 1)
fi

next_poll=0
while true; do
	now=$(date +%s)
	if [ "$now" -ge "$next_poll" ]; then
		next_poll=$((now + poll))
		url=$(latest_url)
		if [ -z "$url" ]; then
			say "could not read the releases of $repo; keeping ${current:-nothing}"
		else
			name=$(basename "$url" .tar.gz)
			[ "$name" = "$install_failed" ] || install_failed="" install_wait=0 install_next=0
			kept=""
			[ -x "versions/$name/bin/buildat_server" ] && kept=1
			if [ "$name" != "$current" ] && [ "$name" != "$bad_release" ] &&
					[ "$name" != "$pending" ] && [ "$name" != "$building" ] &&
					[ "$now" -ge "$install_next" ]; then
				if [ -n "$(install "$url")" ]; then
					install_failed="" install_wait=0 install_next=0
					say "new version: $name"
					building=$name built=() building_kept=$kept
				else
					# From this poll, so that a wait of one poll is the next one
					install_failed=$name
					install_wait=$((install_wait ? install_wait * 2 : poll))
					[ "$install_wait" -gt 3600 ] && install_wait=3600
					install_next=$((now + install_wait))
					say "$name did not install; trying it again in $install_wait s," \
						"at $(date -d "@$install_next" '+%F %T')"
				fi
			fi
		fi
		[ -n "${AITTA:-}" ] && [ -n "$current" ] && follow_aitta
	fi
	# [SERVE_BUILDS] What waits on the build host, every pass
	[ -n "$building" ] && build_release
	[ -n "${app_building[*]:-}" ] && build_aitta
	update_when_quiet
	for i in "${!games[@]}"; do
		pid=${pids[$i]:-}
		if [ -n "$current" ] && [ "${broken[$i]:-}" != "$current" ] &&
				[ -z "${withdrawn[$i]:-}" ] &&
				{ [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; }; then
			if [ -n "$pid" ]; then
				wait "$pid" 2>/dev/null
				status=$?
				pids[$i]=""
				# 20 is a game's own restart, such as apps/vanilla
				# switching its world: again at once
				if [ "$status" = 20 ]; then
					say "${games[$i]} on port ${ports[$i]} restarts itself"
					standin_start "$i"
				else
					say "${games[$i]} on port ${ports[$i]} exited ($status); starting it again in 10 s"
					[ "$status" != 0 ] && [ -n "${trial_since[$i]:-}" ] && app_go_back "$i"
					sleep 10
				fi
			fi
			start "$i"
		fi
		standin_check "$i"
		app_trial_tick "$i"
	done
	# Quicker while a stand-in waits for its server
	# Quickest while one waits for its server's "Listening at"
	# ([SERVE_STANDIN_RACE])
	waiting=""
	for i in "${!games[@]}"; do
		[ -n "${standins[$i]:-}" ] &&
			[ -z "${withdrawn[$i]:-}${standin_build[$i]:-}" ] && waiting=1
	done
	if [ -n "$waiting" ]; then
		sleep 0.1
	elif [ -n "$(printf '%s' "${standins[@]:-}")" ]; then
		sleep 1
	# A poll under the 5 s is kept (a check's)
	elif [ "$poll" -ge 1 ] && [ "$poll" -lt 5 ]; then
		sleep "$poll"
	else
		sleep 5
	fi
done
