# SnapSwitch

Clean-room Swift 6 + AppKit window switcher for macOS built for instant Windows-style `Alt+Tab` (`⌥Tab`) responsiveness — without the slow macOS Space-switching slide animation.

## Requirements

- macOS 15+ (tested on macOS 27.3 `arm64`)
- Swift 6.4+ / Xcode Command Line Tools (`xcode-select --install`)
- **Accessibility** permission (required for global `⌥Tab` hotkey interception and raising windows)
- **Screen Recording** permission (optional — only needed if you switch Settings → Display Style to **Live Thumbnails**)

## Quick Start

### 1. Build & Launch the Menu-Bar App
```zsh
./scripts/run-dev.sh
```
Or build a release `.app` bundle manually:
```zsh
./scripts/build-app.sh --release
open dist/SnapSwitch.app
```
On first launch, click the menu-bar icon → **Grant Accessibility Permission…** and toggle **SnapSwitch** on under **System Settings → Privacy & Security → Accessibility**.

### 2. Run Diagnostic Probe CLI
```zsh
swift run snapswitch-probe env
swift run snapswitch-probe spaces
swift run snapswitch-probe windows
swift run snapswitch-probe jump right
```

### 3. Run Automated Tests
```zsh
swift test
```

## Keeping Permissions Sticky Across Local Rebuilds

Ad-hoc signed (`-`) local rebuilds change the binary hash (`cdhash`), causing macOS TCC to re-ask for Accessibility and Screen Recording on every build. Run the one-time setup script once:

```zsh
./scripts/setup-dev-cert.sh
./scripts/build-app.sh --release
```

This creates and trusts a local `SnapSwitch Dev` code-signing certificate in your login keychain and resets stale ad-hoc TCC entries. Future runs of `./scripts/build-app.sh` and `./scripts/run-dev.sh` automatically pick up `SnapSwitch Dev`, so you only grant permissions once.

## Commercial Packaging & Notarization

`scripts/package-dmg.sh` provides the release pipeline template using `codesign --options runtime`, `xcrun notarytool`, `xcrun stapler`, and `hdiutil` to produce a notarized `.dmg`. See `THIRD_PARTY_NOTICES.md` for permissive attributions.
