#!/bin/bash
# Phase 1 packager: pure OpenJDK Mobile Zero static XCFramework + JavaHost resources (no Unicorn/unidbg).
# Target floor: iOS 15.5 (arm64-apple-ios15.5).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WORK="${APPLE_RUNTIME_WORK:-$ROOT/build/apple-runtime}"
IOS_MIN="${IOS_MIN_VERSION:-15.5}"
TARGET="${1:-ios}"

case "$TARGET" in
  ios) SDK=iphoneos; PLATFORM=iphoneos; CONF=ios-aarch64-zero-release; TRIPLE="arm64-apple-ios${IOS_MIN}" ;;
  ios-simulator) SDK=iphonesimulator; PLATFORM=iphonesimulator; CONF=ios-aarch64-zero-simulator; TRIPLE="arm64-apple-ios${IOS_MIN}-simulator" ;;
  *) echo "Usage: $0 [ios|ios-simulator]" >&2; exit 2 ;;
esac

OUT="$WORK/dist/$PLATFORM"
BOOT="$WORK/boot-jdk/jdk-26.0.2.1+1/Contents/Home"
JDK="$WORK/openjdk-mobile/build/$CONF"
if [ ! -f "$JDK/images/static-libs/lib/zero/libjvm.a" ] || [ ! -f "$JDK/images/static-libs/lib/libmanagement.a" ]; then
  "$SCRIPT_DIR/build-apple-jvm.sh" "$TARGET"
fi

rm -rf "$OUT"
mkdir -p "$OUT/lib" "$OUT/include" "$OUT/Resources/lib/lib/security" "$OUT/Resources/lib/conf/security" "$OUT/Resources/JavaHost/lib"
cp "$SCRIPT_DIR/AppleRuntime.h" "$OUT/include/TVAppleRuntime.h"
cp "$BOOT/include/jni.h" "$BOOT/include/darwin/jni_md.h" "$OUT/include/"

SYSROOT="$(xcrun --sdk "$SDK" --show-sdk-path)"
CLANG="$(xcrun --sdk "$SDK" --find clang)"
"$CLANG" -target "$TRIPLE" -isysroot "$SYSROOT" -fobjc-arc -O2 \
  -I"$OUT/include" -c "$SCRIPT_DIR/AppleRuntime.m" -o "$OUT/AppleRuntime.o"

LIB="$JDK/images/static-libs/lib"
ARCHIVES=("$OUT/AppleRuntime.o" "$LIB/zero/libjvm.a")
for name in java net nio zip jimage verify management; do
  ARCHIVES+=("$LIB/lib$name.a")
done
ARCHIVES+=("$WORK/libffi-$TARGET-3.4.8/install/lib/libffi.a")
xcrun libtool -static -o "$OUT/lib/libTVAppleRuntime.a" "${ARCHIVES[@]}"

xcodebuild -create-xcframework \
  -library "$OUT/lib/libTVAppleRuntime.a" -headers "$OUT/include" \
  -output "$OUT/TVAppleRuntime.xcframework"

# Link JDK modules into a single jimage to prevent SideStore/AltStore CAFEBABE fat Mach-O false positives.
HOST="${APPLE_RUNTIME_HOST_JDK:-$WORK/openjdk-mobile/build/macosx-host/images/jdk}"
if [ ! -x "$HOST/bin/jlink" ]; then
  (cd "$WORK/openjdk-mobile" && sh configure --with-conf-name=macosx-host --disable-warnings-as-errors --with-boot-jdk="$BOOT" && make CONF=macosx-host JOBS="${JOBS:-4}" jdk-image)
fi
MODULES="java.base,java.management,java.logging,java.naming,java.security.sasl,java.xml,jdk.zipfs,jdk.httpserver,jdk.unsupported,jdk.charsets"
LINK="$WORK/jlink-$TARGET"
rm -rf "$LINK"
mkdir -p "$LINK/jmods"
TARGET_PLAT="$(sed -n 's/^OPENJDK_MODULE_TARGET_PLATFORM := //p' "$JDK/spec.gmk")"
"$HOST/bin/jmod" create --class-path "$JDK/jdk/modules/java.base" --target-platform "$TARGET_PLAT" "$LINK/jmods/java.base.jmod"
MODULE_PATH="$LINK/jmods"
for mod in ${MODULES//,/ }; do
  [ "$mod" = java.base ] || MODULE_PATH+=":$JDK/jdk/modules/$mod"
done
"$HOST/bin/jlink" --module-path "$MODULE_PATH" --add-modules "$MODULES" --output "$LINK/image"
cp "$LINK/image/lib/modules" "$OUT/Resources/lib/lib/modules"
cp "$BOOT/conf/security/java.security" "$OUT/Resources/lib/conf/security/"
rsync -a --delete "$BOOT/conf/security/policy/" "$OUT/Resources/lib/conf/security/policy/"
cp "$BOOT/lib/security/cacerts" "$OUT/Resources/lib/lib/security/"
cp "$BOOT/lib/tzdb.dat" "$OUT/Resources/lib/lib/"

# Strip native desktop/Android binaries from JVM dependency jars before bundling into iOS Resources.
strip_native_from_jar() {
  local src_jar="$1"
  local dst_jar="$2"
  python3 - "$src_jar" "$dst_jar" <<'PY'
import sys, zipfile
src_path, dst_path = sys.argv[1], sys.argv[2]
drop_ext = ('.dylib', '.jnilib', '.dll', '.so', '.exe', '.bat', '.cmd')
with zipfile.ZipFile(src_path, 'r') as src, zipfile.ZipFile(dst_path, 'w', zipfile.ZIP_DEFLATED) as dst:
    for info in src.infolist():
        name = info.filename.replace('\\', '/').lower()
        if name.startswith('natives/') or name.endswith(drop_ext):
            continue
        dst.writestr(info, src.read(info.filename))
PY
}

# Compile deepcloud-client tvbox-jar-shim (including AppleBootstrap) into JavaHost/apple-bootstrap.jar.
SHIM_SRC="$ROOT/assets/shims/tvbox-jar-shim"
SHIM_CLASSES="$WORK/shim-classes"
rm -rf "$SHIM_CLASSES"
mkdir -p "$SHIM_CLASSES"
SHIM_CP=""
if [ -n "${TVBOX_DEPS_JAR:-}" ] && [ -f "$TVBOX_DEPS_JAR" ]; then
  strip_native_from_jar "$TVBOX_DEPS_JAR" "$OUT/Resources/JavaHost/lib/tvbox-runtime-deps-jvm.jar"
  SHIM_CP="$OUT/Resources/JavaHost/lib/tvbox-runtime-deps-jvm.jar"
  # Avoid shadowing the fuller Spider class shipped inside tvbox-runtime-deps-jvm.jar.
  if unzip -l "$SHIM_CP" | grep -q 'com/github/catvod/crawler/Spider.class'; then
    find "$SHIM_SRC" -name '*.java' ! -name 'Spider.java' > "$WORK/shim-sources.txt"
  else
    find "$SHIM_SRC" -name '*.java' > "$WORK/shim-sources.txt"
  fi
else
  # Without external okhttp3 deps jar, exclude Spider.java (it imports okhttp3.Dns).
  find "$SHIM_SRC" -name '*.java' ! -name 'Spider.java' > "$WORK/shim-sources.txt"
fi
if [ -n "$SHIM_CP" ]; then
  "$BOOT/bin/javac" -encoding UTF-8 --release 11 -cp "$SHIM_CP" -d "$SHIM_CLASSES" @"$WORK/shim-sources.txt"
else
  "$BOOT/bin/javac" -encoding UTF-8 --release 11 -d "$SHIM_CLASSES" @"$WORK/shim-sources.txt"
fi
"$BOOT/bin/jar" cf "$OUT/Resources/JavaHost/apple-bootstrap.jar" -C "$SHIM_CLASSES" .

# Optional: bundle pure-Java dex2jar jars into JavaHost/lib (cleaned of native binaries).
if [ -n "${DEX2JAR_LIB_DIR:-}" ] && [ -d "$DEX2JAR_LIB_DIR" ]; then
  for d2j_jar in "$DEX2JAR_LIB_DIR"/*.jar; do
    [ -f "$d2j_jar" ] || continue
    strip_native_from_jar "$d2j_jar" "$OUT/Resources/JavaHost/lib/$(basename "$d2j_jar")"
  done
fi

cp "$SCRIPT_DIR/README.md" "$OUT/Resources/JavaHost/NOTICE-APPLE-JVM.md"
echo "Packaged Phase 1 TVAppleRuntime ($TRIPLE): $OUT"
