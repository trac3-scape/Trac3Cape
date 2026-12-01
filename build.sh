#!/usr/bin/env bash
set -euo pipefail
VT_ROOT="$(cd "$(dirname "$0")" && pwd)"
if [ -z "${SDK:-}" ]; then
    if command -v xcrun >/dev/null 2>&1; then
        SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
    else
        SDK="/opt/theos/sdks/iPhoneOS14.5.sdk"
    fi
fi
[ -d "$SDK" ] || { echo "iOS SDK missing: $SDK" >&2; exit 1; }
VT_APP="$VT_ROOT/build/Payload/Trac3Cape.app"
mkdir -p "$VT_APP" "$VT_ROOT/output"
VT_LINKER_FLAG=""
if [ "$(uname -s)" = "Linux" ]; then VT_LINKER_FLAG="-fuse-ld=lld"; fi
clang -target arm64-apple-ios16.0 -isysroot "$SDK" $VT_LINKER_FLAG \
    -fobjc-arc -fblocks -O2 -Wall -Wno-unused-parameter -Wno-deprecated-declarations \
    -framework UIKit -framework Foundation -framework CoreFoundation \
    -framework CoreGraphics -framework WebKit -framework QuartzCore \
    -L"$SDK/usr/lib" -lz -Wl,-rpath,@executable_path/Frameworks -Wl,-headerpad,0x1000 "$VT_ROOT"/src/*.m -o "$VT_APP/Trac3Cape"
cp "$VT_ROOT/src/Info.plist" "$VT_APP/Info.plist"
cp "$VT_ROOT"/src/*.json "$VT_ROOT/src/respring.html" "$VT_APP/"
cp -R "$VT_ROOT/src/RecipePacks" "$VT_APP/"
cp "$VT_ROOT"/src/*.png "$VT_APP/"
for vt_lang in "$VT_ROOT"/src/*.lproj; do cp -R "$vt_lang" "$VT_APP/"; done
cp "$VT_ROOT/Resources/THIRD-PARTY-NOTICES.txt" "$VT_APP/THIRD-PARTY-NOTICES.txt"
cp "$VT_ROOT/UPSTREAM.json" "$VT_APP/UPSTREAM.json"
node "$VT_ROOT/tools/package.cjs"
