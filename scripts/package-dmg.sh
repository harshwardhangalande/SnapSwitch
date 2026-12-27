#!/usr/bin/env zsh
set -euo pipefail

# Release & Notarization Pipeline Template
# Usage:
#   SNAPSWITCH_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#   SNAPSWITCH_NOTARY_PROFILE="snapswitch-notary" \
#   ./scripts/package-dmg.sh

ROOT_DIR="${0:A:h:h}"
APP_DIR="$ROOT_DIR/dist/Release.noindex/SnapSwitch.app"
DMG_PATH="$ROOT_DIR/dist/SnapSwitch.dmg"
ZIP_PATH="$ROOT_DIR/dist/SnapSwitch.zip"

if [[ -z "${SNAPSWITCH_SIGN_IDENTITY:-}" || "$SNAPSWITCH_SIGN_IDENTITY" == "-" ]]; then
  echo "Set SNAPSWITCH_SIGN_IDENTITY to a Developer ID Application certificate before notarizing." >&2
  exit 1
fi

"$ROOT_DIR/scripts/build-app.sh" --release

# Re-sign with hardened runtime & timestamp for notarization
codesign --force --deep --options runtime --timestamp \
  --sign "$SNAPSWITCH_SIGN_IDENTITY" \
  --entitlements "$ROOT_DIR/Packaging/SnapSwitch.entitlements" \
  "$APP_DIR"

if [[ -n "${SNAPSWITCH_NOTARY_PROFILE:-}" ]]; then
  ditto -c -k --keepParent "$APP_DIR" "$ZIP_PATH"
  xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$SNAPSWITCH_NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP_DIR"
  rm -f "$ZIP_PATH"
fi

rm -f "$DMG_PATH"
hdiutil create -volname "SnapSwitch" -srcfolder "$APP_DIR" -ov -format UDZO "$DMG_PATH"

if [[ -n "${SNAPSWITCH_NOTARY_PROFILE:-}" ]]; then
  codesign --force --timestamp --sign "$SNAPSWITCH_SIGN_IDENTITY" "$DMG_PATH"
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$SNAPSWITCH_NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
fi

echo "Packaged release DMG: $DMG_PATH"
