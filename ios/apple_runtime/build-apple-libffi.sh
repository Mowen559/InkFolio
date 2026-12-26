#!/bin/bash
# Adapted from jo32/tvbox-silicon scripts/build-apple-libffi.sh (GPL-3.0-only).
# Target floor aligned with deepcloud-client iOS deployment target (iOS 15.5).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WORK="${APPLE_RUNTIME_WORK:-$ROOT/build/apple-runtime}"
IOS_MIN="${IOS_MIN_VERSION:-15.5}"
TARGET="${1:-ios}"

case "$TARGET" in
  ios) SDK=iphoneos; TRIPLE="arm64-apple-ios${IOS_MIN}" ;;
  ios-simulator) SDK=iphonesimulator; TRIPLE="arm64-apple-ios${IOS_MIN}-simulator" ;;
  *) echo "Usage: $0 [ios|ios-simulator]" >&2; exit 2 ;;
esac

mkdir -p "$WORK"
ARCHIVE="$WORK/libffi-3.4.8.tar.gz"
if [ ! -f "$ARCHIVE" ]; then
  curl -fL --retry 2 https://github.com/libffi/libffi/releases/download/v3.4.8/libffi-3.4.8.tar.gz -o "$ARCHIVE.download"
  mv "$ARCHIVE.download" "$ARCHIVE"
fi
echo "bc9842a18898bfacb0ed1252c4febcc7e78fa139fd27fdc7a3e30d9d9356119b  $ARCHIVE" | shasum -a 256 -c -

if [ ! -d "$WORK/libffi-3.4.8" ]; then
  tar -xzf "$ARCHIVE" -C "$WORK"
fi

BUILD="$WORK/libffi-$TARGET-3.4.8"
mkdir -p "$BUILD"
cd "$BUILD"
SYSROOT="$(xcrun --sdk "$SDK" --show-sdk-path)"
CC="$(xcrun --sdk "$SDK" --find clang) -target $TRIPLE" \
  CFLAGS="-O2 -isysroot $SYSROOT" LDFLAGS="-isysroot $SYSROOT" \
  "$WORK/libffi-3.4.8/configure" --host=aarch64-apple-darwin \
  --disable-shared --enable-static --disable-docs --prefix="$BUILD/install"
make -j "${JOBS:-4}"
make install
test -f "$BUILD/install/lib/libffi.a"
echo "Static libffi ($TRIPLE): $BUILD/install/lib/libffi.a"
