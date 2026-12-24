#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="${0:A:h:h}"
"$ROOT_DIR/scripts/build-app.sh" "${1:-debug}"

pkill -x SnapSwitch || true
sleep 0.2
open "$ROOT_DIR/dist/SnapSwitch.app"
