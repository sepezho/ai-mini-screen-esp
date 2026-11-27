#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/dist/AI Screen.app"
mkdir -p "$PWD/dist"
stage="$(mktemp -d "$PWD/dist/.build.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/AI Screen.app"
mkdir -p "$bundle/Contents/MacOS"
mkdir -p "$bundle/Contents/Resources/AIScreen"
find Firmware/AIScreen -maxdepth 1 -type f \( -name "*.ino" -o -name "*.h" -o -name "*.cpp" \) -exec cp {} "$bundle/Contents/Resources/AIScreen/" \;
cp Firmware/boards.json "$bundle/Contents/Resources/boards.json"
mkdir -p "$bundle/Contents/Resources/ai-screen"
cp Resources/ai-screen/SKILL.md "$bundle/Contents/Resources/ai-screen/SKILL.md"
cp Build/AIScreen.plist "$bundle/Contents/Info.plist"
for arch in arm64 x86_64; do
    xcrun swiftc -O -target "$arch-apple-macos14.0" -parse-as-library \
        Sources/*.swift -o "$stage/app-$arch"
done
xcrun lipo -create "$stage"/app-{arm64,x86_64} -output "$bundle/Contents/MacOS/AIScreen"
codesign --force --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
if [[ -e "$app" ]]; then
    mv "$app" "$stage/previous.app"
fi
if ! mv "$bundle" "$app"; then
    [[ ! -e "$stage/previous.app" ]] || mv "$stage/previous.app" "$app"
    exit 1
fi
