#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

swift build -c release --product DeskControl

APP="build/DeskControl.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/DeskControl "$APP/Contents/MacOS/DeskControl"
cp Sources/DeskControl/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

echo "Built $APP"
