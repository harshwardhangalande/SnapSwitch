# SnapSwitch

Source-available, clean-room **Swift 6 + AppKit** window switcher for macOS built for instant Windows-style switching — without macOS's slow Space-switching slide animation.

- **Download (macOS 15+, Apple Silicon):** [Latest Release (`v1.0.0`)](https://github.com/harshwardhangalande/SnapSwitch/releases/latest)
- **Website & Comparison:** `https://harshwardhangalande.github.io/SnapSwitch/` *(enable GitHub Pages from `main` → `/docs`)*
- **License:** All Rights Reserved — Source-Available ([LICENSE](LICENSE)). Personal local builds only; redistribution is not permitted. Zero GPL-3.0 code; permissive attributions live in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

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
| Instant Space jump (no slide animation) | Built-in (macOS 27 IOHID + legacy fallback) | Uses standard macOS Space switching |
| Global `⌘Tab` override | `HID`-level event tap (`⌘Tab`, optional `⌥Tab` / `⌃Tab`) | Supported |
| Backward step | **`Shift` alone** while holding modifier | `Shift+Tab` |
| Direct number jump (`1`–`9`) | Built-in with corner badges | Configurable shortcuts |
| High-res window Peek (hold `E` / `` ` `` / `Space`) | Built-in (`1440 px` floating panel) | Not built-in |
| In-switcher actions (`W` / `Q` / `H` / `M`) | Built-in with fullscreen validation & beep | Built-in |
| Start at Login | Built-in (`SMAppService.mainApp`) | Built-in |
| Maturity, localization & broad macOS support | `v1.0.0` (macOS 15+, Apple Silicon `arm64`) | Very mature, broad OS & language coverage |

*Factual comparison based on publicly available behavior of `alt-tab-macos`. SnapSwitch is an independent project and is not affiliated with or derived from AltTab.*

## Free Core vs. Pro (Planned)

Core switching features shipped today stay free for personal local builds. Pro is planned as a **one-time license** (no subscription) for signed/notarized auto-updating builds and advanced power-user workflows.

### Free Core (Personal Builds, Today)
- Instant Space jumping (`Auto`, `Modern macOS 27 IOHID`, `Legacy Dock Swipe`, `Safe Fallback`)
- `⌘Tab` / `⌥Tab` / `⌃Tab` switching with `120 ms` quick-tap & `Shift`-only reverse
- Live thumbnail grid, `Icons + Titles` fallback, and 2D arrow navigation
- Quick actions (`W`, `Q`, `H`, `M`, `1`–`9` direct jump) and high-res **Peek** (`E` / `` ` `` / `Space`)
- Start at Login, diagnostics copy, and `snapswitch-probe` CLI

### SnapSwitch Pro (Planned — One-Time License)
- Signed, notarized, auto-updating releases (zero manual cert setup)
- **Space Swimlanes:** Group windows visually in left-to-right physical Space order
- **Window Teleport:** Pull/push windows across Spaces without switching
- **Pinned Duo Warp:** Instant ping-pong between two pinned windows across Spaces
- **Named Contexts:** Tag and filter windows into *Work*, *Study*, or *Focus* sets
- **Smart Privacy Blur:** Auto-blur sensitive apps during screen sharing or calls
- **Fuzzy Type-to-Filter & Trackpad Haptic Scrub:** Keyboard filtering and `NSHapticFeedbackManager` scroll scrubbing
- **Cursor-Follow Switch & Speed Telemetry:** Multi-monitor cursor centering + cumulative animation time saved

## Requirements

- macOS 15+ (tested on macOS 27.3 `arm64`)
- Swift 6+ / Xcode Command Line Tools (`xcode-select --install`)
- **Accessibility** permission (required for `HID`-level `⌘Tab` / `⌥Tab` interception and raising windows)
- **Screen Recording** permission (optional — only needed for live window thumbnails and Peek)

## Quick Start

### Option A: Download Release (`v1.0.0`, Apple Silicon)
Download `SnapSwitch-1.0.0-arm64.dmg` (or `.zip`) from [GitHub Releases](https://github.com/harshwardhangalande/SnapSwitch/releases/latest), drag `SnapSwitch.app` to `/Applications`, and run once to clear the macOS quarantine attribute (current builds are ad-hoc signed and not yet notarized):

```zsh
xattr -cr /Applications/SnapSwitch.app
open /Applications/SnapSwitch.app
```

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

Or use the dev loop script:
```zsh
./scripts/run-dev.sh
```

### 3. Diagnostic Probe CLI & Tests
```zsh
swift run snapswitch-probe env
swift run snapswitch-probe spaces
swift run snapswitch-probe windows
swift run snapswitch-probe jump right

swift test
```

## Commercial Packaging & Notarization

`scripts/package-dmg.sh` provides the release pipeline template using `codesign --options runtime`, `xcrun notarytool`, `xcrun stapler`, and `hdiutil` to produce a notarized `.dmg`. License and update-checker seams live in [CommercialSeams.swift](Sources/SnapSwitchCore/Commercial/CommercialSeams.swift). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for permissive attributions.

## License & Publishing Notes
- Licensed under [LICENSE](LICENSE) (All Rights Reserved — Source-Available; personal local builds allowed, no redistribution).
- Enable **Settings → Pages → Build and deployment → Deploy from a branch (`main` / `/docs`)** to publish the comparison site.
