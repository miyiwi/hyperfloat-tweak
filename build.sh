#!/bin/sh
# Build output/HyperFloat.dylib on macOS.
# Works with plain Xcode command line tools (xcrun); Theos is optional.
set -e
cd "$(dirname "$0")"

ARCH="${ARCH:-arm64e}"
MINVER="15.0"

if ! command -v xcrun >/dev/null 2>&1; then
  echo "xcrun not found: run this on macOS with Xcode command line tools." >&2
  exit 1
fi

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CC="xcrun clang"
mkdir -p output build/obj

SRCS="tweak/HFConfig.m tweak/HFLog.m tweak/HFTopBar.m tweak/HFResizeHandle.m tweak/HFBootstrap.m tweak/HFCrash.m"

OBJS=""
for src in $SRCS; do
  obj="build/obj/$(basename "$src" .m).o"
  OBJS="$OBJS $obj"
  echo "CC $src"
  $CC -target ${ARCH}-apple-ios${MINVER} -isysroot "$SDK" -miphoneos-version-min=${MINVER} \
      -fobjc-arc -fmodules -O2 -fvisibility=hidden -DNDEBUG \
      -I tweak -c "$src" -o "$obj"
done

echo "LD output/HyperFloat.dylib"
$CC -target ${ARCH}-apple-ios${MINVER} -isysroot "$SDK" -miphoneos-version-min=${MINVER} \
    -dynamiclib -install_name @executable_path/HyperFloat.dylib \
    -framework UIKit -framework Foundation -framework CoreGraphics \
    -o output/HyperFloat.dylib $OBJS

echo "OK -> output/HyperFloat.dylib"
file output/HyperFloat.dylib 2>/dev/null || true
