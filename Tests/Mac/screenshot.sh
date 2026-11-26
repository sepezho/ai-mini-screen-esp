#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Status Test.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Build/AIScreen.plist "$app/Contents/Info.plist"
cp Firmware/boards.json "$app/Contents/Resources/boards.json"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.sepezho.aiscreen.test' "$app/Contents/Info.plist"
xcrun swiftc -DAISCREEN_TEST -parse-as-library Sources/*.swift -o "$app/Contents/MacOS/AIScreen"
AISCREEN_TEST_INBOX="$tmp/inbox" CODEX_HOME="$tmp/codex" CLAUDE_CONFIG_DIR="$tmp/claude" \
AISCREEN_TEST_SCREENSHOTS="$PWD/dist/screenshots" "$app/Contents/MacOS/AIScreen"
