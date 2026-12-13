#!/bin/sh
# Builds a standalone "Codex Usage.app" with an ad-hoc signature.
set -eu

cd "$(dirname "$0")/.."

swift build -c release

APP="build/Codex Usage.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

cp .build/release/CodexUsage "$APP/Contents/MacOS/CodexUsage"
cp packaging/Info.plist "$APP/Contents/Info.plist"

codesign --force --sign - "$APP"

echo "Built $APP"
