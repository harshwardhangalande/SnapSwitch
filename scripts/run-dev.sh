#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="${0:A:h:h}"
"$ROOT_DIR/scripts/build-app.sh" "${1:-debug}"

pkill -x SnapSwitch || true
sleep 0.2
if [[ "${1:-debug}" == "--release" || "${1:-debug}" == "release" ]]; then
  open "$ROOT_DIR/dist/Release.noindex/SnapSwitch.app"
else
  open "$ROOT_DIR/dist/Development.noindex/SnapSwitch.app"
fi
