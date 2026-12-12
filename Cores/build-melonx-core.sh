#!/usr/bin/env bash
# Builds MeloNX as PeachyMeloNX.framework for iOS.
#
# Run this on macOS with Xcode and the .NET iOS workload. It cannot run on Linux:
# the .NET iOS workload needs Apple's toolchain to link NativeAOT output.
#
#   dotnet workload install ios
#   Cores/build-melonx-core.sh
#
# Output: PeachyEmu/Frameworks/PeachyMeloNX.framework

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
MELONX="${MELONX_SOURCE:-$ROOT/../iosemu/MeloNX}"
OUT="$ROOT/Frameworks"
NAME="PeachyMeloNX"
STAGE="$ROOT/.build-cores/melonx"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "error: this script needs macOS. .NET cannot link an iOS binary on Linux." >&2
    echo "       Build the framework on a Mac, or in a macOS CI runner, then copy" >&2
    echo "       $OUT/$NAME.framework into the app." >&2
    exit 1
fi

for tool in dotnet xcodebuild; do
    command -v "$tool" >/dev/null || { echo "error: $tool is not installed." >&2; exit 1; }
done

[[ -d "$MELONX/src/Ryujinx.Library" ]] || {
    echo "error: MeloNX source not found at $MELONX" >&2
    echo "       Set MELONX_SOURCE=/path/to/MeloNX." >&2
    exit 1
}

echo "==> 1/5 Copying the PeachyEmu bridge into MeloNX"
cp "$HERE/melonx_peachy.cs" "$MELONX/src/Ryujinx.Library/melonx_peachy.cs"

publish_library() {
    # DISABLE_UPDATER turns off the desktop updater, exactly as MeloNX's own iOS
    # build does. Extra arguments come from the caller, one per word; CI uses
    # that to skip the Xcode version check.
    # shellcheck disable=SC2086
    dotnet publish "$MELONX/src/Ryujinx.Library/Ryujinx.Library.csproj" \
        -c Release \
        -r ios-arm64 \
        -p:ExtraDefineConstants=DISABLE_UPDATER \
        -p:ValidateXcodeVersion=${VALIDATE_XCODE:-true} \
        --self-contained true \
        -o "$STAGE/publish" \
        $EXTRA_PUBLISH_ARGS
}

echo "==> 2/5 Publishing Ryujinx.Library for ios-arm64"
rm -rf "$STAGE"
mkdir -p "$STAGE"
extra_args="${EXTRA_PUBLISH_ARGS:-}"
if [[ "$extra_args" == *ValidateXcodeVersion=false* ]]; then
    VALIDATE_XCODE=false
    EXTRA_PUBLISH_ARGS="${extra_args//-p:ValidateXcodeVersion=false/}"
fi
publish_library

# A shared library is what the app loads. If this .NET version writes a static
# library instead, ask for a shared one and publish again.
if ! find "$STAGE/publish" -maxdepth 1 -name '*.dylib' | grep -q .; then
    echo "    no .dylib yet: publishing again with NativeLib=Shared"
    rm -rf "$STAGE/publish"
    EXTRA_PUBLISH_ARGS="$EXTRA_PUBLISH_ARGS -p:NativeLib=Shared"
    publish_library
fi

echo "==> 3/5 Packing the runtime output into a framework"
# A .NET iOS self-contained publish writes lib<Assembly>.dylib plus the managed
# assemblies. The dylib is the Mach-O that exports our melonx_* entry points.
DYLIB="$(find "$STAGE/publish" -maxdepth 1 -name '*.dylib' | head -n 1)"
if [[ -z "$DYLIB" ]]; then
    echo "error: no dylib in $STAGE/publish. The publish wrote:" >&2
    ls -la "$STAGE/publish" >&2
    exit 1
fi

FW="$STAGE/$NAME.framework"
rm -rf "$FW"
mkdir -p "$FW"
cp "$DYLIB" "$FW/$NAME"

# The managed assemblies travel beside the dylib; the runtime finds them by
# name, so they keep their original file names.
for file in "$STAGE/publish"/*.dll "$STAGE/publish"/*.json; do
    [[ -e "$file" ]] && cp "$file" "$FW/"
done

cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>$NAME</string>
    <key>CFBundleIdentifier</key><string>app.peachy.emu.core.melonx</string>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundlePackageType</key><string>FMWK</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>MinimumOSVersion</key><string>17.0</string>
</dict>
</plist>
PLIST

echo "==> 4/5 Checking the entry points exist"
missing=""
for symbol in melonx_initialize melonx_set_layer melonx_load_keys \
              melonx_start melonx_stop melonx_pause melonx_button \
              melonx_stick melonx_is_running melonx_last_error; do
    if ! nm -gU "$FW/$NAME" 2>/dev/null | grep -q " _$symbol\$"; then
        missing="$missing $symbol"
    fi
done

if [[ -n "$missing" ]]; then
    if [[ "${PEACHY_REQUIRE_SYMBOLS:-0}" == "1" ]]; then
        echo "error: these entry points are not exported:$missing" >&2
        echo "       Check that melonx_peachy.cs was compiled into the library." >&2
        exit 1
    fi
    echo "warning: not exported:$missing" >&2
    echo "         Check that melonx_peachy.cs was compiled into the library." >&2
fi

echo "==> 5/5 Copying the framework into the app"
mkdir -p "$OUT"
rm -rf "$OUT/$NAME.framework"
cp -R "$FW" "$OUT/"

echo
echo "Built $OUT/$NAME.framework"
echo "Next: sign it with the app identity, then run xtool dev."
