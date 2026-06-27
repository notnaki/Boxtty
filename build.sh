#!/bin/sh
# Build the Boxtty app (XcodeGen project) + the boxtty CLI (SwiftPM).
# Artifacts go to ./dist — kept OUT of the source dir (the case-insensitive
# `Boxtty/` sources must never collide with a `boxtty` file).
set -e
cd "$(dirname "$0")"

command -v xcodegen >/dev/null || { echo "need xcodegen: brew install xcodegen"; exit 1; }

# App
xcodegen generate
xcodebuild -project Boxtty.xcodeproj -scheme Boxtty -configuration Debug -derivedDataPath .build-app build >/dev/null

# CLI (+ embedded Lua)
swift build -c release >/dev/null

mkdir -p dist
rm -rf dist/Boxtty.app dist/boxtty
cp -R .build-app/Build/Products/Debug/Boxtty.app dist/Boxtty.app
cp    "$(swift build -c release --show-bin-path)/boxtty" dist/boxtty

echo "✓ dist/Boxtty.app  and  dist/boxtty"
echo "  run app:   open dist/Boxtty.app"
echo "  CLI:       swift run boxtty commands   (or dist/boxtty commands)"
echo "  Lua:       swift run boxtty run examples/init.lua"
