The Android app ([ANDROID_TWA_RUN])
===================================
The web client as a Trusted Web Activity: the browser helper's
LauncherActivity opens https://play.buildat.org/ in Chrome, full screen.
The app holds no client of its own; what it shows follows the site.

applicationId org.buildat.client, never changed (a later native client
installs as its update). versionCode from VERSION: major * 1000000 +
minor * 1000 + patch (0.8.35 -> 8035).

Building (JDK 17+, the Android SDK in ANDROID_HOME or local.properties):
    cd android && ./gradlew assembleRelease
    -> build/outputs/apk/release/buildat-release.apk
-PstartUrl=http://localhost:PORT/ opens another origin
(util/android_twa_check.sh, by adb reverse).

Signing
-------
One key for the GitHub releases and Google Play (Play App Signing with
this key uploaded, not one Google makes), so either install updates the
other. With ANDROID_KEYSTORE_FILE, ANDROID_KEYSTORE_PASSWORD,
ANDROID_KEY_ALIAS and ANDROID_KEY_PASSWORD set the release is signed with
it; without them with the debug key (~/.android/debug.keystore).

Making the key, once, kept offline (Play wants it valid past 2033):
    keytool -genkeypair -v -keystore buildat-release.jks -alias buildat \
        -keyalg RSA -keysize 4096 -validity 36500
The repository's secrets for .github/workflows/package.yml:
    ANDROID_KEYSTORE_B64       base64 -w0 buildat-release.jks
    ANDROID_KEYSTORE_PASSWORD  the store's password
    ANDROID_KEY_ALIAS          buildat
    ANDROID_KEY_PASSWORD       the key's password
Without them CI signs with its runner's own debug key, a new one each run:
such packages do not update each other.

The site's asset link
---------------------
Chrome shows the app full screen only when the site names the app's key;
without it the app is a Custom Tab with an address bar. The hosting (not
this tree) serves https://play.buildat.org/.well-known/assetlinks.json as
application/json:

[{
  "relation": ["delegate_permission/common.handle_all_urls"],
  "target": {
    "namespace": "android_app",
    "package_name": "org.buildat.client",
    "sha256_cert_fingerprints": ["<the key's SHA-256, AA:BB:...>"]
  }
}]

The fingerprint:
    keytool -list -v -keystore buildat-release.jks -alias buildat | grep SHA256
or from a built package (the package job prints it), as hex without the
colons, which assetlinks.json wants in pairs, upper case:
    apksigner verify --print-certs buildat-*-android.apk
