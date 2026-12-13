#!/bin/bash
# tier: full
# cost: ~2 min (2026-12-13)
# needs: network
# covers: android/** src/client/web/index.html src/client/web/manifest.webmanifest builtin/network/network.cpp
# [ANDROID_TWA_RUN] The Android app (android/, a Trusted Web Activity of
# the web client) builds with no signing secrets, debug-signed, its
# versionCode from VERSION; a server serves the page's web app manifest
# and its icon. With the AVD (ANDROID_AVD, default buildat_phone; or a
# running device by ANDROID_SERIAL) the app, built with this check's local
# server as its start URL, opens the client full screen in Chrome and
# reaches the launch menu (its log line read over CDP). The emulator has
# no DNS, so nothing leaves the machine (needs: network is Gradle's
# downloads); the page comes by adb reverse. Chrome's command line on the
# device turns asset link verification off for the local origin, which a
# real site does by /.well-known/assetlinks.json (android/README.txt).
# Needs web/ from util/build_web.sh, the Android SDK (ANDROID_HOME or
# ~/Android/Sdk) with platform 36, a JDK 17+, and node 22 for the device.
#   util/android_twa_check.sh
set -u
. "$(dirname "$0")/check_lib.sh"
here=$(cd "$(dirname "$0")/.." && pwd)
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Android/Sdk}
adb=$ANDROID_HOME/platform-tools/adb
[ -d "$ANDROID_HOME/platforms" ] || skip "no Android SDK ($ANDROID_HOME)"
command -v java > /dev/null || skip "no JDK"
[ -s "$here/web/index.html" ] || skip "no web/ (util/build_web.sh)"
tmp=$(mktemp -d "/tmp/buildat_android_twa.XXXXXX")
pids=()
serial=${ANDROID_SERIAL:-}
emu=
cleanup() {
	[ -n "$emu" ] && "$adb" -s "$serial" emu kill > /dev/null 2>&1
	for p in "${pids[@]}"; do kill "$p" 2>/dev/null; done
	[ -n "${KEEP_TMP:-}" ] && echo "kept $tmp" || rm -rf "${tmp:?}"
}
trap cleanup EXIT
fail() { echo "FAIL: $*"; KEEP_TMP=1; exit 1; }
cd "$here"

BUILDAT_LUANTI_LIST=http://127.0.0.1:9 \
start_server "$tmp/play.log" "STATUS Listening" 120 auto \
	Build/bin/buildat_server -m apps/play -D "$tmp/srv" -l 3 ||
	fail "the play server ($tmp/play.log)"
pids+=($SERVER_PID)
P=$SERVER_PORT
curl -s -m 5 "http://127.0.0.1:$P/" | grep -q 'rel="manifest"' ||
	fail "the page links no manifest"
curl -s -m 5 "http://127.0.0.1:$P/manifest.webmanifest" |
	python3 -c 'import json,sys; m=json.load(sys.stdin); assert m["display"] == "fullscreen" and m["icons"]' ||
	fail "the manifest"
curl -s -m 5 "http://127.0.0.1:$P/buildat_icon.png" | cmp -s - client/data/buildat_icon.png ||
	fail "the manifest's icon"
echo "ok: the manifest and its icon"

url="http://localhost:$P/"
(cd android && ./gradlew -q --no-daemon assembleRelease -PstartUrl="$url") \
	> "$tmp/gradle.log" 2>&1 || fail "the build ($tmp/gradle.log)"
apk=android/build/outputs/apk/release/buildat-release.apk
bt=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
"$bt/apksigner" verify --print-certs "$apk" 2> /dev/null | grep -q "CN=Android Debug" ||
	fail "not debug-signed"
IFS=. read -r ma mi pa < VERSION
"$bt/aapt2" dump badging "$apk" | grep -q "package: name='org.buildat.client' versionCode='$((ma * 1000000 + mi * 1000 + pa))'" ||
	fail "the package name or versionCode ($("$bt/aapt2" dump badging "$apk" | head -1))"
echo "ok: built, debug-signed, $(stat -c %s "$apk") bytes"

if [ -z "$serial" ]; then
	avd=${ANDROID_AVD:-buildat_phone}
	"$ANDROID_HOME/emulator/emulator" -list-avds 2> /dev/null | grep -qx "$avd" || {
		echo "PASS: the app builds and the manifest is served (no AVD $avd: not run)"
		exit 0
	}
	# -read-only: beside another of the AVD, and nothing kept
	serial=emulator-5590
	"$ANDROID_HOME/emulator/emulator" -avd "$avd" -no-window -no-audio \
		-no-snapshot -read-only -gpu host -port 5590 -dns-server 127.0.0.1 \
		> "$tmp/emu.log" 2>&1 &
	pids+=($!)
	emu=$!
	timeout 120 "$adb" -s "$serial" wait-for-device || fail "the emulator ($tmp/emu.log)"
	for _ in $(seq 240); do
		[ "$("$adb" -s "$serial" shell getprop sys.boot_completed | tr -d '\r')" = 1 ] && break
		sleep 0.5
	done
fi
a() { "$adb" -s "$serial" "$@"; }
a install -r "$apk" > "$tmp/install.log" 2>&1 || fail "install ($tmp/install.log)"
a reverse tcp:$P tcp:$P > /dev/null || fail "adb reverse"
a shell "echo '_ --disable-fre --no-default-browser-check --no-first-run --disable-digital-asset-link-verification-for-url=http://localhost:$P' > /data/local/tmp/chrome-command-line"
a shell am force-stop com.android.chrome
cdp=$(a forward tcp:0 localabstract:chrome_devtools_remote) || fail "adb forward"
a shell am start -n org.buildat.client/com.google.androidbrowserhelper.trusted.LauncherActivity > /dev/null
# The page's console until the launch menu's line, then its display mode
cat > "$tmp/cdp.js" <<'JS'
const [port, prefix] = process.argv.slice(2);
setTimeout(() => { console.log('timeout'); process.exit(1); }, 120000);
(async () => {
	let page;
	while(!page){
		try {
			const l = await (await fetch(`http://127.0.0.1:${port}/json`)).json();
			page = l.find(t => t.type === 'page' && t.url.startsWith(prefix));
		} catch(e){}
		if(!page) await new Promise(r => setTimeout(r, 200));
	}
	const ws = new WebSocket(page.webSocketDebuggerUrl);
	const send = (id, method, params) => ws.send(JSON.stringify({id, method, params}));
	ws.onopen = () => send(1, 'Runtime.enable');
	ws.onmessage = (ev) => {
		const m = JSON.parse(ev.data);
		if(m.method === 'Runtime.consoleAPICalled'){
			const s = m.params.args.map(a => a.value ?? a.description ?? '').join(' ');
			console.log(s);
			if(/launch_menu: [0-9]+ rows in/.test(s))
				send(2, 'Runtime.evaluate', {returnByValue: true, expression:
					'["fullscreen", "standalone", "minimal-ui", "browser"].find(d => ' +
					'matchMedia("(display-mode: " + d + ")").matches) + ", " + ' +
					'innerWidth + "x" + innerHeight'});
		} else if(m.id === 2){
			console.log('display-mode ' + m.result.result.value);
			process.exit(0);
		}
	};
})();
JS
node "$tmp/cdp.js" "$cdp" "$url" > "$tmp/page.log" 2>&1 ||
	fail "no launch menu ($tmp/page.log; adb -s $serial exec-out screencap -p)"
a forward --remove tcp:$cdp
# (WebGL shows black in the emulator's screenshots; an address bar would show)
a exec-out screencap -p > "$tmp/screen.png"
# A Trusted Web Activity in immersive mode; a Custom Tab (no verified
# asset link) is "browser", with an address bar
v=$(grep "^display-mode " "$tmp/page.log" | cut -d' ' -f2-)
[ "${v%%,*}" = fullscreen ] || fail "not full screen: $v ($tmp/screen.png)"
echo "PASS: the app builds debug-signed, opens the local client full screen in Chrome ($v) and reaches the launch menu"
