#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="${0:A:h:h}"
CONFIGURATION="${1:-debug}"
if [[ "$CONFIGURATION" == "--release" || "$CONFIGURATION" == "release" ]]; then
  BUILD_CONFIG="release"
  APP_DIR="$ROOT_DIR/dist/Release.noindex/SnapSwitch.app"
else
  BUILD_CONFIG="debug"
  APP_DIR="$ROOT_DIR/dist/Development.noindex/SnapSwitch.app"
fi
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

resolve_sign_identity() {
  if [[ -n "${SNAPSWITCH_SIGN_IDENTITY:-}" ]]; then
    printf '%s\n' "$SNAPSWITCH_SIGN_IDENTITY"
    return
  fi

  local dev_cert
  dev_cert="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(SnapSwitch Dev\)".*/\1/p' | head -n 1 || true)"
  if [[ -n "$dev_cert" ]]; then
    printf '%s\n' "$dev_cert"
    return
  fi

  local first_valid
  first_valid="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(.*\)".*/\1/p' | head -n 1 || true)"
  if [[ -n "$first_valid" ]]; then
    printf '%s\n' "$first_valid"
    return
  fi

  printf '%s\n' "-"
}

SIGN_IDENTITY="$(resolve_sign_identity)"

cd "$ROOT_DIR"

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

if [[ -d "$APP_DIR" ]]; then
  mkdir -p "$ROOT_DIR/dist/Previous.noindex"
  mv "$APP_DIR" "$ROOT_DIR/dist/Previous.noindex/SnapSwitch-$BUILD_CONFIG-$(date +%Y%m%d-%H%M%S).app"
fi
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/SnapSwitch"
chmod +x "$MACOS_DIR/SnapSwitch"
cp "$ROOT_DIR/Packaging/Info.plist" "$CONTENTS_DIR/Info.plist"
if [[ "$BUILD_CONFIG" == "debug" ]]; then
  plutil -replace CFBundleVersion -string "10d1" "$CONTENTS_DIR/Info.plist"
fi
if [[ -f "$ROOT_DIR/Packaging/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Packaging/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi
if [[ -f "$ROOT_DIR/Packaging/AppIcon-Dark.icns" ]]; then
  cp "$ROOT_DIR/Packaging/AppIcon-Dark.icns" "$RESOURCES_DIR/AppIcon-Dark.icns"
fi

echo "Signing $APP_DIR with identity: $SIGN_IDENTITY"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  echo "Note: Ad-hoc signing changes the app hash on every rebuild. Run ./scripts/setup-dev-cert.sh once so macOS remembers Accessibility & Screen Recording." >&2
fi

codesign --force --deep --identifier com.snapswitch.app --sign "$SIGN_IDENTITY" --entitlements "$ROOT_DIR/Packaging/SnapSwitch.entitlements" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

if pgrep -x SnapSwitch >/dev/null 2>&1; then
  echo "Note: SnapSwitch is currently running. Quit or kill it before relaunching $APP_DIR (e.g. pkill -x SnapSwitch && open \"$APP_DIR\")."
fi

echo "Built and verified: $APP_DIR"
