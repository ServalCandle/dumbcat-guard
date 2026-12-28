#!/usr/bin/env bash
# Build XSimSpoof.apk (legacy Xposed API 82 module for Vector / LSPosed; scope com.twitter.android).
# Usage: ./build.sh [versionCode] [versionName]
# Toolchain paths are the same PC toolchain used by ../app/build.sh.
set -e
ROOT="${DC_TOOLCHAIN:-$HOME/Downloads/dumbcat-build}"
ROOTW="$(cd "$ROOT" && pwd -W 2>/dev/null || echo "$ROOT")"
BT="$ROOTW/tmp_xspoof/bt/android-37.0"
JHP="$ROOT/tmp_xspoof/jdk/jdk-17.0.21.1+2"
AJAR="$ROOTW/tmp_xspoof/platform/android-37.2/android.jar"
XAPI="$ROOTW/tmp_xspoof/api-82.jar"
HERE="$(cd "$(dirname "$0")" && pwd)"
KS="${DC_XSIM_KS:-$HERE/debug.keystore}"
KS_PASS="${DC_XSIM_KS_PASS:-android}"
VER_CODE="${1:-1}"
VER_NAME="${2:-1.0}"
export JAVA_HOME="$ROOT/tmp_xspoof/jdk/jdk-17.0.21.1+2"
export PATH="$JHP/bin:$PATH"

cd "$HERE"
if [ ! -f "$KS" ]; then
  echo "keystore $KS missing - generating a fresh debug keystore (not committed)"
  "$JHP/bin/keytool" -genkeypair -keystore "$KS" -storepass "$KS_PASS" -keypass "$KS_PASS" \
      -alias xsim -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=XSim" >/dev/null 2>&1
fi
rm -rf build
mkdir -p build/classes
"$BT/aapt2.exe" link -o build/base.apk -I "$AJAR" --manifest AndroidManifest.xml \
    --min-sdk-version 29 --target-sdk-version 36 \
    --version-code "$VER_CODE" --version-name "$VER_NAME"
javac -encoding UTF-8 -source 8 -target 8 \
    -bootclasspath "$AJAR;$BT/core-lambda-stubs.jar" \
    -cp "$XAPI" \
    -d build/classes src/com/servalcandle/xsim/*.java
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --lib "$AJAR" --min-api 29 \
    --output build build/classes/com/servalcandle/xsim/*.class
python - <<'PY'
import zipfile
with zipfile.ZipFile('build/base.apk', 'a', zipfile.ZIP_DEFLATED) as z:
    z.write('build/classes.dex', 'classes.dex')
    z.write('assets/xposed_init', 'assets/xposed_init')
PY
"$BT/zipalign.exe" -f -p 4 build/base.apk build/aligned.apk
"$BT/apksigner.bat" sign --ks "$KS" --ks-pass "pass:$KS_PASS" --key-pass "pass:$KS_PASS" \
    --ks-key-alias xsim --out build/XSimSpoof.apk build/aligned.apk
"$BT/apksigner.bat" verify --print-certs build/XSimSpoof.apk | head -3
ls -la build/XSimSpoof.apk
md5sum build/XSimSpoof.apk
