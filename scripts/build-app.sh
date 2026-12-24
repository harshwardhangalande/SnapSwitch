#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="${0:A:h:h}"
CONFIGURATION="${1:-debug}"
APP_DIR="$ROOT_DIR/dist/SnapSwitch.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
SIGN_IDENTITY="${SNAPSWITCH_SIGN_IDENTITY:--}"

cd "$ROOT_DIR"

if [[ "$CONFIGURATION" == "--release" || "$CONFIGURATION" == "release" ]]; then
  BUILD_CONFIG="release"
else
  BUILD_CONFIG="debug"
fi

echo "Building SnapSwitchApp ($BUILD_CONFIG, arm64)..."
SWIFT_FLAGS=(-c "$BUILD_CONFIG" --arch arm64)
if [[ "${SNAPSWITCH_DISABLE_SWIFT_SANDBOX:-0}" == "1" ]]; then
  SWIFT_FLAGS+=(--disable-sandbox)
fi

swift build "${SWIFT_FLAGS[@]}" --product SnapSwitchApp

BIN_PATH="$(swift build "${SWIFT_FLAGS[@]}" --show-bin-path)/SnapSwitchApp"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Built binary not found at $BIN_PATH" >&2
  exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/SnapSwitch"
chmod +x "$MACOS_DIR/SnapSwitch"
cp "$ROOT_DIR/Packaging/Info.plist" "$CONTENTS_DIR/Info.plist"

echo "Signing $APP_DIR with identity: $SIGN_IDENTITY"
codesign --force --deep --sign "$SIGN_IDENTITY" --entitlements "$ROOT_DIR/Packaging/SnapSwitch.entitlements" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "Built and verified: $APP_DIR"
