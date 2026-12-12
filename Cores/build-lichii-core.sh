#!/usr/bin/env bash
# Builds lichii as PeachyLichii.framework for iOS.
#
# lichii is CMake and C++. It needs an iOS SDK and a clang that targets arm64-apple-ios.
# On a Mac that is Xcode. On Linux, Swift's xtool can supply the SDK but not the
# C++ standard library for iOS, so treat macOS as the supported host.
#
#   Cores/build-lichii-core.sh
#
# Output: PeachyEmu/Frameworks/PeachyLichii.framework

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
LICHII="${LICHII_SOURCE:-$ROOT/../iosemu/lichii}"
OUT="$ROOT/Frameworks"
NAME="PeachyLichii"
STAGE="$ROOT/.build-cores/lichii"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "warning: this script expects macOS with Xcode." >&2
    echo "         On Linux, lichii can only be configured, not linked for iOS." >&2
fi

[[ -d "$LICHII/src" ]] || {
    echo "error: lichii source not found at $LICHII" >&2
    echo "       Set LICHII_SOURCE=/path/to/lichii." >&2
    exit 1
}

command -v cmake >/dev/null || { echo "error: cmake is not installed." >&2; exit 1; }
command -v xcrun >/dev/null || {
    echo "error: xcrun is not installed. lichii needs the iOS SDK from Xcode." >&2
    echo "       The shim in Cores/lichii/ is written and waiting; the framework" >&2
    echo "       build is the remaining step. See Docs/CORES.md." >&2
    exit 1
}

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
ARCH="arm64"
DEPLOY="17.0"

echo "==> 1/4 Copying the PeachyEmu shim into lichii"
# The shim is the only file this script adds. It implements peachy_lichii.h,
# which is the contract between lichii and PeachyEmu.
cp "$HERE/peachy_lichii.h" "$LICHII/src/peachy_lichii.h"
if [[ ! -f "$LICHII/src/peachy_lichii.cpp" ]]; then
    echo "error: $LICHII/src/peachy_lichii.cpp is missing." >&2
    echo "       Implement the nine functions in peachy_lichii.h first." >&2
    echo "       Docs/CORES.md lists the lichii files each one calls." >&2
    exit 1
fi

echo "==> 2/4 Configuring CMake for iphoneos/$ARCH"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cmake -S "$LICHII" -B "$STAGE" -G Ninja \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_SYSROOT="$SDK" \
    -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOY" \
    -DCMAKE_BUILD_TYPE=Release \
    -DENABLE_QT=OFF \
    -DENABLE_SDL2=OFF \
    -DENABLE_CUBEB=OFF \
    -DENABLE_TESTS=OFF \
    -DENABLE_VULKAN=OFF \
    -DBUILD_PEACHY_SHIM=ON

echo "==> 3/4 Building"
cmake --build "$STAGE" --target peachy_lichii

echo "==> 4/4 Packing PeachyLichii.framework"
LIB="$(find "$STAGE" -name 'libpeachy_lichii*.dylib' -o -name 'libpeachy_lichii*.a' | head -n 1)"
[[ -n "$LIB" ]] || { echo "error: peachy_lichii was not built." >&2; exit 1; }

FW="$STAGE/$NAME.framework"
rm -rf "$FW"
mkdir -p "$FW"
cp "$LIB" "$FW/$NAME"

cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>$NAME</string>
    <key>CFBundleIdentifier</key><string>app.peachy.emu.core.lichii</string>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundlePackageType</key><string>FMWK</string>
    <key>MinimumOSVersion</key><string>$DEPLOY</string>
</dict>
</plist>
PLIST

mkdir -p "$OUT"
rm -rf "$OUT/$NAME.framework"
cp -R "$FW" "$OUT/"

echo
echo "Built $OUT/$NAME.framework"
