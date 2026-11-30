#!/bin/bash
# Builds a universal, ad-hoc signed DeskControl.app and packs it into a DMG.
set -euo pipefail

cd "$(dirname "$0")/.."

PLIST="Sources/DeskControl/Info.plist"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")
FLAGS=(-c release --product DeskControl --arch arm64 --arch x86_64)

swift build "${FLAGS[@]}"
BIN=$(swift build "${FLAGS[@]}" --show-bin-path)/DeskControl

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/DeskControl.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/DeskControl"
# Remove debug symbol entries, which record local build paths.
strip -S -x "$APP/Contents/MacOS/DeskControl"
cp "$PLIST" "$APP/Contents/Info.plist"
cp LICENSE "$APP/Contents/Resources/LICENSE"
if strings -a "$APP/Contents/MacOS/DeskControl" | grep -qF -e "$PWD" -e "$HOME"; then
    echo "error: the binary contains local build paths" >&2
    exit 1
fi
codesign --force --sign - "$APP"
ln -s /Applications "$STAGE/Applications"

mkdir -p build
DMG="build/DeskControl-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -quiet -volname "DeskControl $VERSION" -srcfolder "$STAGE" -format UDZO "$DMG"
(cd build && shasum -a 256 "DeskControl-$VERSION.dmg" > "DeskControl-$VERSION.dmg.sha256")
echo "Built $DMG"
