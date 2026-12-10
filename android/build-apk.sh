#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_MAIN="$SCRIPT_DIR/app/src/main"
ASSETS_DIR="$APP_MAIN/assets"
RES_DIR="$APP_MAIN/res"
MANIFEST="$APP_MAIN/AndroidManifest.xml"
JAVA_SRC="$APP_MAIN/java"

BUILD_TOOLS="/opt/android-sdk/build-tools/35.0.0"
PLATFORM_JAR="/opt/android-sdk/platforms/android-35/android.jar"
BUILD_DIR="/tmp/apk-build"
KEYSTORE_DIR="/home/antigravity/.android-keystore"
KEYSTORE_PATH="$KEYSTORE_DIR/release.keystore"
KEY_ALIAS="balancemanager"
KEY_PASS="balance2026!"

OUT_APK_KO="/tmp/말일잔액관리기.apk"
OUT_APK_EN="/tmp/month-end-balance-manager.apk"

mkdir -p "$ASSETS_DIR" "$BUILD_DIR/gen" "$BUILD_DIR/classes" "$BUILD_DIR/dex" "$KEYSTORE_DIR"
rm -rf "$BUILD_DIR/gen/"* "$BUILD_DIR/classes/"* "$BUILD_DIR/dex/"*
rm -f "$BUILD_DIR/res.zip" "$BUILD_DIR/unaligned.apk" "$BUILD_DIR/aligned.apk"

# Sync latest index.html into Android assets
cp "$REPO_DIR/index.html" "$ASSETS_DIR/index.html"

# 1. Compile Android resources
"$BUILD_TOOLS/aapt2" compile --dir "$RES_DIR" -o "$BUILD_DIR/res.zip"

# 2. Link resources + manifest + assets -> base APK and R.java
"$BUILD_TOOLS/aapt2" link \
  -o "$BUILD_DIR/unaligned.apk" \
  -I "$PLATFORM_JAR" \
  --manifest "$MANIFEST" \
  -A "$ASSETS_DIR" \
  --java "$BUILD_DIR/gen" \
  "$BUILD_DIR/res.zip"

# 3. Compile Java sources (MainActivity + generated R.java)
mapfile -t JAVA_FILES < <(find "$JAVA_SRC" "$BUILD_DIR/gen" -name "*.java")
javac --release 11 -classpath "$PLATFORM_JAR" -d "$BUILD_DIR/classes" "${JAVA_FILES[@]}"

# 4. Convert all compiled .class files (including inner classes) to classes.dex
mapfile -t CLASS_FILES < <(find "$BUILD_DIR/classes" -name "*.class")
"$BUILD_TOOLS/d8" --min-api 24 --lib "$PLATFORM_JAR" --output "$BUILD_DIR/dex" "${CLASS_FILES[@]}"

# 5. Inject classes.dex into unaligned APK
python3 - <<PY
import zipfile
with zipfile.ZipFile("$BUILD_DIR/unaligned.apk", "a", compression=zipfile.ZIP_DEFLATED) as zf:
    zf.write("$BUILD_DIR/dex/classes.dex", "classes.dex")
PY

# 6. Zipalign BEFORE signing
"$BUILD_TOOLS/zipalign" -p -f 4 "$BUILD_DIR/unaligned.apk" "$BUILD_DIR/aligned.apk"

# 7. Generate release keystore outside repo if absent
if [ ! -f "$KEYSTORE_PATH" ]; then
  keytool -genkeypair -v \
    -keystore "$KEYSTORE_PATH" \
    -alias "$KEY_ALIAS" \
    -keyalg RSA -keysize 2048 -validity 10000 \
    -storepass "$KEY_PASS" -keypass "$KEY_PASS" \
    -dname "CN=eisystem, OU=Mobile, O=eisystem, L=Seoul, ST=Seoul, C=KR"
fi

# 8. Sign APK (v1 + v2 + v3)
"$BUILD_TOOLS/apksigner" sign \
  --v1-signing-enabled true \
  --v2-signing-enabled true \
  --v3-signing-enabled true \
  --ks "$KEYSTORE_PATH" \
  --ks-key-alias "$KEY_ALIAS" \
  --ks-pass "pass:$KEY_PASS" \
  --key-pass "pass:$KEY_PASS" \
  --out "$OUT_APK_KO" \
  "$BUILD_DIR/aligned.apk"

cp "$OUT_APK_KO" "$OUT_APK_EN"
echo "Built signed APK: $OUT_APK_KO and $OUT_APK_EN"
