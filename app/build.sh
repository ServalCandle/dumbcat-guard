#!/usr/bin/env bash
# Rebuild DumbCatData.apk with the Android build-tools + JDK (no Android Studio).
# No secrets live in this repo:
#   DC_APPKEY     optional build-time fallback key (default: read from DC_AUTH_CONF; empty = none)
#   DC_AUTH_CONF  panel_auth.conf to read appkey from (default: $HOME/Downloads/dumbcat-build/tmp_authy/panel_auth.conf)
#   DC_KS         signing keystore (default: ./dumbcat.ks; NOT committed)
#   DC_KS_PASS    keystore + key password (required)
#   DC_TOOLCHAIN  toolchain root (default: $HOME/Downloads/dumbcat-build)
# Usage: DC_KS_PASS=... ./build.sh [versionCode] [versionName]
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${DC_TOOLCHAIN:-$HOME/Downloads/dumbcat-build}"
ROOTW="$(cd "$ROOT" && pwd -W 2>/dev/null || echo "$ROOT")"
BT="$ROOTW/tmp_xspoof/bt/android-37.0"
JHP="$ROOT/tmp_xspoof/jdk/jdk-17.0.21.1+2"
AJAR="$ROOTW/tmp_xspoof/platform/android-37.2/android.jar"
VER_CODE="${1:-13}"
VER_NAME="${2:-2.2}"
KS="${DC_KS:-$HERE/dumbcat.ks}"
CONF="${DC_AUTH_CONF:-$ROOT/tmp_authy/panel_auth.conf}"

if [ "${DC_APPKEY+x}" = "x" ]; then AK="$DC_APPKEY"; else
  AK="$(sed -n 's/^appkey=//p' "$CONF" 2>/dev/null | head -n 1 | tr -d ' \r\n')"
fi
# AK may be empty: public builds ship no key; the app reads the per-device key written by
# the module into its private files dir at install time.
: "${DC_KS_PASS:?set DC_KS_PASS (keystore password)}"
[ -f "$KS" ] || {
  echo "ERROR: keystore not found: $KS" >&2
  echo "Generate one (not committed): keytool -genkeypair -keystore dumbcat-guard/app/dumbcat.ks -alias dumbcat -keyalg RSA -keysize 2048 -validity 10000" >&2
  exit 1
}

export JAVA_HOME="$ROOT/tmp_xspoof/jdk/jdk-17.0.21.1+2"
export PATH="$JHP/bin:$PATH"

cd "$HERE"
rm -rf build
mkdir -p build/gen build/classes build/src
cp -r src/src/. build/src/
python - "$HERE/build/src/com/servalcandle/dumbcat/MainActivity.java" "$AK" <<'PY'
import sys
p, ak = sys.argv[1], sys.argv[2]
s = open(p, encoding='utf-8').read()
assert '__DC_APPKEY__' in s, 'APP_KEY placeholder missing in MainActivity.java'
open(p, 'w', encoding='utf-8', newline='').write(s.replace('__DC_APPKEY__', ak))
PY
"$BT/aapt2.exe" compile --dir src/res -o build/res.zip
"$BT/aapt2.exe" link -o build/base.apk -I "$AJAR" --manifest src/AndroidManifest.xml \
    --java build/gen build/res.zip \
    --min-sdk-version 26 --target-sdk-version 34 \
    --version-code "$VER_CODE" --version-name "$VER_NAME" --auto-add-overlay
javac -encoding UTF-8 -source 8 -target 8 \
    -bootclasspath "$AJAR;$BT/core-lambda-stubs.jar" \
    -d build/classes build/gen/com/servalcandle/dumbcat/R.java build/src/com/servalcandle/dumbcat/*.java
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --lib "$AJAR" --min-api 26 \
    --output build build/classes/com/servalcandle/dumbcat/*.class
python - <<'PY'
import zipfile
with zipfile.ZipFile('build/base.apk','a',zipfile.ZIP_DEFLATED) as z:
    z.write('build/classes.dex','classes.dex')
PY
"$BT/zipalign.exe" -f -p 4 build/base.apk build/aligned.apk
"$BT/apksigner.bat" sign --ks "$KS" --ks-pass env:DC_KS_PASS --key-pass env:DC_KS_PASS \
    --ks-key-alias dumbcat --out build/DumbCatData.apk build/aligned.apk
"$BT/apksigner.bat" verify --print-certs build/DumbCatData.apk | head -3
ls -la build/DumbCatData.apk
md5sum build/DumbCatData.apk
