# SnapSwitch

Source-available, clean-room **Swift 6 + AppKit** window switcher for macOS built for instant Windows-style switching — without macOS's slow Space-switching slide animation.

- **Download (macOS 15+, Apple Silicon):** [Latest Release (`v1.0.1`)](https://github.com/harshwardhangalande/SnapSwitch/releases/latest)
- [Visit the SnapSwitch website and try the interactive demo](https://harshwardhangalande.github.io/SnapSwitch/)
- **License:** All Rights Reserved — Source-Available ([LICENSE](LICENSE)). Personal local builds only; redistribution is not permitted. Zero GPL-3.0 code; permissive attributions live in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## What’s new in v1.0.1

Quick taps use the cached window order and validate the selected process and window before activation. Holding the shortcut still shows the same switcher. An instant jump must reach its intended display and Space. If it fails, SnapSwitch attempts native activation. Copy Diagnostics reports focus confirmation and recovery status without window titles or app names.

Meeting Mode hides protected titles and blurs their previews, including Peek. Automatic sharing detection is heuristic. Enable Privacy Blur manually before presenting and check your rules. It only affects SnapSwitch previews. Windows you open retain their original contents.

On first launch, use the existing Settings window to grant Accessibility. SnapSwitch retries the keyboard shortcut automatically once access is available. Screen Recording remains optional. Select Icons + Titles for operation without screenshots.

## What's Built Today

- **Instant Space Switching (No Slide Animation):** Uses modern macOS 27+ serialized IOHID dock-swipe payloads (`CGEvent` field `4205`), legacy dock-swipe fallback, or native animation safe fallback.
- **Native `⌘Tab` Override (`HID` Tap):** Intercepts `⌘Tab` ahead of Dock via `.cghidEventTap`, with optional `⌥Tab` / `⌃Tab` support and untouched regular `⌘` shortcuts.
- **AltTab-Style Frosted HUD + Silent Quick-Tap:** Live window thumbnails via compositor-first `SLSHWCaptureWindowList` with coalesced `SCScreenshotManager` fallback, variable-aspect rows, Space/state badges, `Icons + Titles` mode, and a `120 ms` silent quick-tap grace delay.
- **One-Handed Controls:**
  - `Tab` steps forward; **`Shift` alone** steps backward (not `Shift+Tab`).
  - `↑↓←→` 2D directional navigation across rows.
  - **`W`** close window, **`Q`** quit app, **`H`** toggle hide/unhide, **`M`** toggle minimize/unminimize (plays the macOS alert beep when macOS disallows an action on native fullscreen Spaces).
  - **`1`–`9`** direct jump via subtle corner badges.
  - Hold **`E`**, **`` ` ``**, or **`Space`** for **Peek** — a zoomed high-resolution (`1440 px`) preview that closes as soon as you release the key, without switching Spaces or stealing focus.
- **Quality of Life:** Includes `SnapSwitch Settings` itself in the switcher, a Screen Recording permission circuit-breaker (stops repeated OS popups), **Start at Login** (`SMAppService.mainApp`), and the `snapswitch-probe` diagnostic CLI.

## SnapSwitch vs. AltTab

Both apps solve macOS window switching well. **AltTab** (`alt-tab-macos`) is a mature, beloved GPL-3.0 project with years of polish and deep customization; SnapSwitch is an independent, clean-room source-available app focused on instant cross-Space jumping and one-handed ergonomics.

| Feature | SnapSwitch | AltTab (`alt-tab-macos`) |
| --- | --- | --- |
| License | All Rights Reserved — Source-Available ([LICENSE](LICENSE)), zero GPL code | GPL-3.0 |
| Tech stack | Swift 6 + programmatic AppKit | Swift + AppKit |
| Instant Space jump (no slide animation) | Built-in (macOS 27 IOHID + legacy fallback) | [Skipping Space animations is an open request](https://github.com/lwouis/alt-tab-macos/issues/5555) |
| Global `⌘Tab` override | `HID`-level event tap (`⌘Tab`, optional `⌥Tab` / `⌃Tab`) | Supported |
| Backward step | **`Shift` alone** while holding modifier | Configurable previous-window shortcut |
| Direct number jump (`1`–`9`) | Built-in with corner badges | Configurable shortcuts |
| High-res window Peek (hold `E` / `` ` `` / `Space`) | Built-in (`1440 px` floating panel) | [Full-size preview of the selected window](https://alt-tab.app/features) |
| In-switcher actions (`W` / `Q` / `H` / `M`) | Built-in with fullscreen validation & beep | Built-in |
| Start at Login | Built-in (`SMAppService.mainApp`) | Built-in |
| Maturity, localization & broad macOS support | macOS 15+, Apple Silicon `arm64` | Very mature, broad OS & language coverage |

*Factual comparison based on publicly available behavior of `alt-tab-macos`. SnapSwitch is an independent project and is not affiliated with or derived from AltTab.*

## Requirements

- macOS 15+ (tested on macOS 27.3 `arm64`)
- Swift 6+ / Xcode Command Line Tools (`xcode-select --install`)
- **Accessibility** permission (required for `HID`-level `⌘Tab` / `⌥Tab` interception and raising windows)
- **Screen Recording** permission (optional — only needed for live window thumbnails and Peek)

## Quick Start

### Option A: Download Release (`v1.0.1`, Apple Silicon)
[Download the DMG](https://github.com/harshwardhangalande/SnapSwitch/releases/download/v1.0.1/SnapSwitch-1.0.1-arm64.dmg) · [Download the ZIP](https://github.com/harshwardhangalande/SnapSwitch/releases/download/v1.0.1/SnapSwitch-1.0.1-arm64.zip) · [SHA-256 checksums](https://github.com/harshwardhangalande/SnapSwitch/releases/download/v1.0.1/SHA256SUMS.txt) · [Release notes](https://github.com/harshwardhangalande/SnapSwitch/releases/tag/v1.0.1)

1. Quit any running copy of SnapSwitch from the menu bar.
2. Open the DMG and drag SnapSwitch to Applications, or unzip the archive and move the app there.
3. Open SnapSwitch from Applications. Grant Accessibility for switching and optionally Screen Recording for previews. After upgrading, check both permissions again if switching or previews stop working.

The public packages are ad-hoc signed and have not been notarized by Apple. macOS may block the first launch. Check the release source and checksum before deciding whether to open the app. You can also build from source below.

### Option B: Build from Source

#### 1. Create a Local Dev Signing Cert (Recommended, One-Time)
Ad-hoc signed (`-`) rebuilds change the binary hash (`cdhash`), causing macOS to re-ask for Accessibility and Screen Recording on every build. Run once so permissions stay sticky (and `SMAppService` Launch at Login has a proper signature):

```zsh
./scripts/setup-dev-cert.sh
```

### 2. Build & Launch
```zsh
./scripts/build-app.sh --release
pkill -x SnapSwitch; open dist/SnapSwitch.app
```

Debug builds use `dist/Development.noindex/SnapSwitch.app` and identify themselves as `1.0.1-dev` in diagnostics. To launch a debug build, use the dev loop script.
```zsh
./scripts/run-dev.sh
```

### 3. Diagnostic Probe CLI & Tests
```zsh
swift run snapswitch-probe env
swift run snapswitch-probe spaces
swift run snapswitch-probe windows  # local output includes window titles
swift run snapswitch-probe jump right

swift test

# Optional, read-only timing comparison with two or more windows open
SNAPSWITCH_BENCHMARK=1 swift test -c release --filter quickTapMetadataBenchmark
```

The benchmark compares the earlier stale-snapshot scan and layout against targeted window and Space validation. It prints timing statistics without window titles, takes no screenshots and does not change focus. Actual keyboard-to-focus latency also depends on macOS and the destination application.

## Packaging & Notarization

`scripts/package-dmg.sh` provides a release pipeline template using `codesign --options runtime`, `xcrun notarytool`, `xcrun stapler`, and `hdiutil` to produce a notarized `.dmg`. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for permissive attributions.

## License & Publishing Notes
- Licensed under [LICENSE](LICENSE) (All Rights Reserved — Source-Available; personal local builds allowed, no redistribution).
- GitHub Pages publishes the comparison site from `main` in `/docs`.
