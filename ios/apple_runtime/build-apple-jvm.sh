#!/bin/bash
# Adapted from jo32/tvbox-silicon scripts/build-apple-jvm.sh (GPL-3.0-only).
# Phase 1: OpenJDK Mobile Zero interpreter targeting iOS 14.0+ (no JIT, no Unicorn).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WORK="${APPLE_RUNTIME_WORK:-$ROOT/build/apple-runtime}"
SOURCE="$WORK/openjdk-mobile"
REVISION="c1ed06aaef34c8dccf71e236d1ffa20918a77cfb"
IOS_MIN="${IOS_MIN_VERSION:-14.0}"
TARGET="${1:-ios}"

case "$TARGET" in
  ios) SDK=iphoneos; CONF=ios-aarch64-zero-release; MINIMUM="-arch arm64 -miphoneos-version-min=${IOS_MIN}" ;;
  ios-simulator) SDK=iphonesimulator; CONF=ios-aarch64-zero-simulator; MINIMUM="-arch arm64 -mios-simulator-version-min=${IOS_MIN}" ;;
  *) echo "Usage: $0 [ios|ios-simulator]" >&2; exit 2 ;;
esac

mkdir -p "$WORK"
fetch() {
  local url="$1" destination="$2" digest="$3"
  if [ ! -f "$destination" ]; then
    curl -fL --retry 2 "$url" -o "$destination.download"
    mv "$destination.download" "$destination"
  fi
  echo "$digest  $destination" | shasum -a 256 -c -
}

BOOT="$WORK/boot-jdk/jdk-26.0.2.1+1/Contents/Home"
if [ ! -x "$BOOT/bin/java" ]; then
  HOST_ARCH="$(uname -m)"
  if [ "$HOST_ARCH" = "arm64" ]; then
    BOOT_URL='https://github.com/adoptium/temurin26-binaries/releases/download/jdk-26.0.2.1%2B1/OpenJDK26U-jdk_aarch64_mac_hotspot_26.0.2.1_1.tar.gz'
    BOOT_SHA='8c77a069a150c5b1c80280269ba062463053ebb7619ddef38dcfe3921fc60bdd'
  else
    BOOT_URL='https://github.com/adoptium/temurin26-binaries/releases/download/jdk-26.0.2.1%2B1/OpenJDK26U-jdk_x64_mac_hotspot_26.0.2.1_1.tar.gz'
    BOOT_SHA='e1b58af4ef2089f6de66bdadd5c77a661adfad8340d5b8e19771a76ab5f02188'
  fi
  fetch "$BOOT_URL" "$WORK/boot-jdk.tar.gz" "$BOOT_SHA"
  mkdir -p "$WORK/boot-jdk"
  tar -xzf "$WORK/boot-jdk.tar.gz" -C "$WORK/boot-jdk"
fi

fetch https://download2.gluonhq.com/mobile/mobile-support-20250106.zip \
  "$WORK/mobile-support.zip" 5793dd8700612fe0c5a1cbbfb280464167aea5944b3c01f32b340542976e9440
if [ ! -d "$WORK/support/support" ]; then
  unzip -q "$WORK/mobile-support.zip" -d "$WORK/support"
fi

if [ ! -d "$SOURCE/.git" ]; then
  git clone --depth 1 https://github.com/openjdk/mobile.git "$SOURCE"
fi
if [ "$(git -C "$SOURCE" rev-parse HEAD)" != "$REVISION" ]; then
  git -C "$SOURCE" fetch origin "$REVISION"
  git -C "$SOURCE" checkout --detach "$REVISION"
fi

PATCH="$SCRIPT_DIR/patches/openjdk-apple-zero.patch"
if git -C "$SOURCE" apply --check "$PATCH" 2>/dev/null; then
  git -C "$SOURCE" apply "$PATCH"
else
  git -C "$SOURCE" apply --reverse --check "$PATCH"
fi

"$SCRIPT_DIR/build-apple-libffi.sh" "$TARGET"
SYSROOT="$(xcrun --sdk "$SDK" --show-sdk-path)"
SUPPORT="$WORK/support/support"
FFI="$WORK/libffi-$TARGET-3.4.8/install"

CLANG_BIN="$(xcrun --sdk "$SDK" --find clang)"
CLANGXX_BIN="$(xcrun --sdk "$SDK" --find clang++)"

cd "$SOURCE"
sh configure --with-conf-name="$CONF" --disable-warnings-as-errors \
  --openjdk-target=aarch64-macos-ios --with-jvm-variants=zero --with-boot-jdk="$BOOT" \
  --with-libffi-include="$FFI/include" --with-libffi-lib="$FFI/lib" \
  --with-cups-include="$SUPPORT/cups-2.3.6" --with-sysroot="$SYSROOT" \
  --with-extra-cflags="$MINIMUM" --with-extra-cxxflags="$MINIMUM" --with-extra-ldflags="$MINIMUM" \
  CPP="$CLANG_BIN -E $MINIMUM -isysroot $SYSROOT" \
  CXXCPP="$CLANGXX_BIN -E $MINIMUM -isysroot $SYSROOT" \
  || {
    echo "--- configure failed: relevant config.log lines ---" >&2
    grep -n -C 2 -E "error:|clang -E|cpp -E|failed program" config.log | tail -n 120 >&2 || true
    exit 1
  }

make CONF="$CONF" JOBS="${JOBS:-4}" hotspot-static-libs java.base-static-libs java.management-static-libs
make CONF="$CONF" JOBS="${JOBS:-4}" java.management-java java.logging-java java.naming-java \
  java.security.sasl-java java.xml-java jdk.httpserver-java jdk.zipfs-java jdk.unsupported-java jdk.charsets-java
make CONF="$CONF" static-libs-image-only

test -f "$SOURCE/build/$CONF/images/static-libs/lib/zero/libjvm.a"
echo "Zero static libraries ($MINIMUM): $SOURCE/build/$CONF/images/static-libs/lib"
