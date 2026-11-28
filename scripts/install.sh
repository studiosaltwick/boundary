#!/bin/bash
# install from a checkout
#   scripts/install.sh            app + enforcer (asks for your password)
#   scripts/install.sh --app-only just the app
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $EUID -eq 0 ]] && { echo "Run as yourself, not root (it will ask for sudo)."; exit 1; }

./scripts/build.sh

if [[ "${1:-}" == "--app-only" ]]; then
    osascript -e 'quit app "Boundary"' 2>/dev/null || true
    rm -rf /Applications/Boundary.app
    cp -R build/Boundary.app /Applications/
    open /Applications/Boundary.app
    echo "Installed /Applications/Boundary.app"
else
    sudo env BOUNDARY_PREFIX="$PWD/build" ./scripts/boundary install
fi
