#!/bin/bash
# release build -> build/Boundary.app + BoundaryAgent.app
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck disable=SC2086
swift build -c release ${SWIFT_BUILD_FLAGS:-}
APP=build/Boundary.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/BoundaryApp "$APP/Contents/MacOS/Boundary"
cp .build/release/boundary-mcp "$APP/Contents/MacOS/boundary-mcp"
mkdir -p "$APP/Contents/Resources"
[[ -f support/AppIcon.icns ]] && cp support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp support/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null

# enforcer is its own app so macOS can give it App Management
AGENT=build/BoundaryAgent.app
rm -rf "$AGENT"
mkdir -p "$AGENT/Contents/MacOS" "$AGENT/Contents/Resources"
cp .build/release/boundaryd "$AGENT/Contents/MacOS/boundaryd"
cp support/Agent-Info.plist "$AGENT/Contents/Info.plist"
[[ -f support/AppIcon.icns ]] && cp support/AppIcon.icns "$AGENT/Contents/Resources/AppIcon.icns"
codesign --force --sign - --identifier local.boundary.agent "$AGENT" >/dev/null
echo "Built $APP and $AGENT"
