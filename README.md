# SnapSwitch

Source-available, clean-room **Swift 6 + AppKit** window switcher for macOS built for instant Windows-style switching — without macOS's slow Space-switching slide animation.

**v1.1.3 · Build 15 · Apple Silicon · macOS 15 or later**

[Download DMG](https://github.com/harshwardhangalande/SnapSwitch/releases/download/v1.1.3/SnapSwitch-1.1.3-arm64.dmg) · [Download ZIP](https://github.com/harshwardhangalande/SnapSwitch/releases/download/v1.1.3/SnapSwitch-1.1.3-arm64.zip) · [SHA-256 checksums](https://github.com/harshwardhangalande/SnapSwitch/releases/download/v1.1.3/SHA256SUMS.txt) · [Release notes](https://github.com/harshwardhangalande/SnapSwitch/releases/tag/v1.1.3)

- [Visit the SnapSwitch website and try the interactive demo](https://harshwardhangalande.github.io/SnapSwitch/)
- **License:** All Rights Reserved — Source-Available ([LICENSE](LICENSE)). Personal local builds only; redistribution is not permitted. Zero GPL-3.0 code; permissive attributions live in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## What’s new in v1.1.3

- **Close and hide reliably.** W closes the selected window and H toggles the app’s visibility, even during the switcher delay. Release Command to dismiss, or press Tab again to keep browsing. Apps can still request confirmation before closing or refuse a hide.
- **Pins come first.** Press P to pin or unpin a window. Pinned windows stay in shortcut order, followed by unpinned windows and then apps without windows.
- **Return to your previous window.** A quick ⌘Tab follows window history across pinned and grouped windows. Hold Command and press Tab again to browse in display order.
- **Predictable keyboard selection.** Holding Tab selects once. Releasing Space after Peek keeps the selected window even when the pointer is parked over a different preview.
- **Reopen after closing with W.** In instant switching mode, SnapSwitch tries to return to the window’s desktop before reopening the app. If that desktop is unavailable, macOS can still handle the reopen.

## Previous release · v1.1.2

- **Finder stays in reach.** Close the last Finder window and look for its icon after the window previews. If Finder isn’t running, selecting its icon opens your home folder.
- **Larger app icons.** Apps without windows now use up to 112 points in the grid and 44 points in the list. Window card dimensions and shortcuts stay the same.
- **More reliable Dock entries.** Helper windows no longer hide an app’s icon. SnapSwitch checks again when you close a window from the switcher and avoids duplicate icons for apps with real windows, including minimized windows and windows on other Spaces.

[Try the redesigned website](https://harshwardhangalande.github.io/SnapSwitch/#switcherDemo) to close a sample window and reopen it from its icon.

## Previous release · v1.1.1

Hold **⌘Tab** to see running Dock apps that have no open windows. Their icons appear alphabetically after your windows. Choose an icon to send the usual macOS reopen request. Each app decides what opens. Hidden and excluded app settings still apply.

- **Rapid switching** updates the most recently used window in place, combines repeated refreshes and skips a display lookup when the target is already on the active Space.
- **Window selection** tracks focus changes within an app, rechecks the last active document after a group of windows opens and restores minimized windows before raising them.
- **Shortcut recovery** handles missed modifier releases, interrupted shortcuts, sleep, wake and changes to permissions or connected displays. Late events from an earlier shortcut can no longer cancel a newer one.
- **Preview caching** limits memory use, releases unused images and checks window ownership, dimensions and age before reusing a thumbnail. Temporary capture failures can recover.

Existing keyboard shortcuts, preferences, window cards and the default 120 ms delay before showing the switcher stay the same.

## Desktop ↔ fullscreen benchmarks · v1.1.1 build 10

Median time after releasing Command, measured on one Apple M1 Mac with 8 GB of memory, its built-in display and macOS 27.3.1. Each switcher ran separately for ten measured transitions.

| Switcher | Visual markers settled | Target received keyboard focus |
|---|---:|---:|
| **SnapSwitch v1.1.1 build 10** | **47.13 ms** | 51.52 ms |
| Native macOS | 320.75 ms | **11.65 ms** |
| AltTab 11.12.0 | 446.54 ms | 14.55 ms |

SnapSwitch reached the final image position first in this sample. macOS and AltTab reported focus sooner. The visual test checks six markers in captured frames. Timing varies by hardware and workload.

Across 120 rapid switches per build, the 95th percentile fell from 19.04 ms in the earlier **1.1.1 build 4** to **14.75 ms in build 10**. The ordinary desktop median rose slightly from 11.91 to 12.36 ms. All 196 recorded switches in the final run reached the intended window, including tests with 10, 30 and 60 windows.

In separate two-minute samples SnapSwitch averaged 0.543% of one CPU core and 30.98 MiB of memory. AltTab averaged 1.058% and 28.17 MiB. These short samples cannot predict battery life.

[Benchmark report](Benchmarks/BUILD-10.md) · [Raw samples](Benchmarks/followup.csv) · [Reproduction guide](Benchmarks/README.md)

## Switching options

Open **SnapSwitch → Switching Options…** from the menu bar or Settings. Older preferences load automatically. The default shortcuts, preview size and quick-tap delay stay the same.

| Feature | How to use it |
| --- | --- |
| Snap Pins | While holding the switcher modifier, press `P` to pin or unpin the selected window. Press `1`–`9` to jump. Accent badges mark reserved numbers. Drag numbers in **Pins** to swap slots, set a nickname or assign an app. Enable **Launch** for an app to open it when closed. |
| Search | Hold the modifier, press `/` and type part of a title, document name, app or nickname. Fuzzy matching works with skipped letters. Combine terms like `@notes #2 budget`. Filters include `/min`, `/hidden` and `/full`. Enter filters after opening search. Use arrows or Tab to move, release to switch, or press Esc once to leave search and again to cancel. |
| Shortcuts | Record additional shortcuts for all windows, the current Space, active display, current app or pins. Choose Shift alone or Shift+Tab for reverse switching. Remap actions in **Shortcuts**. Conflict checks cover SnapSwitch bindings and reserved navigation keys. Check macOS and other apps separately. |
| App Rules | Keep windows together, show just the most recent one, exclude an app, skip it on quick taps or disable previews and Peek. Pass shortcuts through while an app is active or only in full screen. |
| Previews | Turn on adaptive sizing or choose a base height from 80 to 200 points and one to six visible rows. Extra rows scroll. Previews nearest the selection load first. |
| Timing | Use **Settings → Copy Diagnostics** to see median and 95th percentile times from modifier release to confirmed focus. |

App pins follow the most recently used matching window. A window pin follows a live window as its title changes. After relaunch it needs a unique match for the original title. An unavailable pin keeps its number. SnapSwitch stores a title hash for matching. Nicknames are saved as entered. Protected titles and nicknames are excluded from search while Privacy Blur is active. Search terms stay in memory during switching.

## Switching and privacy

Quick taps use the cached window order and validate the selected process and window before activation. Holding the shortcut still shows the same switcher. An instant jump must reach its intended display and Space. If it fails, SnapSwitch attempts native activation. Copy Diagnostics reports focus confirmation and recovery status without window titles or app names.

Meeting Mode hides protected titles and blurs their previews, including Peek. Automatic sharing detection is heuristic. Enable Privacy Blur manually before presenting and check your rules. It only affects SnapSwitch previews. Windows you open retain their original contents.

On first launch, use the existing Settings window to grant Accessibility. SnapSwitch retries the keyboard shortcut automatically once access is available. Screen Recording remains optional. Select Icons + Titles for operation without screenshots.

## What's Built Today

- **Instant Space Switching (No Slide Animation):** Uses modern macOS 27+ serialized IOHID dock-swipe payloads (`CGEvent` field `4205`), legacy dock-swipe fallback, or native animation safe fallback.
- **Native `⌘Tab` Override (`HID` Tap):** Intercepts `⌘Tab` ahead of Dock via `.cghidEventTap`, with optional `⌥Tab` / `⌃Tab` support and untouched regular `⌘` shortcuts.
- **AltTab-Style Frosted HUD + Silent Quick-Tap:** Live window thumbnails via compositor-first `SLSHWCaptureWindowList` with coalesced `SCScreenshotManager` fallback, variable-aspect rows, Space/state badges, `Icons + Titles` mode, and a `120 ms` silent quick-tap grace delay.
- **One-Handed Controls:**
  - `Tab` steps forward; **`Shift` alone** steps backward by default. Choose `Shift+Tab` in Switching Options.
  - `↑↓←→` 2D directional navigation across rows.
  - **`W`** close window, **`Q`** quit app, **`H`** toggle hide/unhide, **`M`** toggle minimize/unminimize (plays the macOS alert beep when macOS disallows an action on native fullscreen Spaces).
  - **`1`–`9`** direct jump via subtle corner badges.
  - Hold **`E`**, **`` ` ``**, or **`Space`** for **Peek** — a zoomed high-resolution (`1440 px`) preview that closes as soon as you release the key, without switching Spaces or stealing focus.
- **Quality of Life:** Includes `SnapSwitch Settings` itself in the switcher, a Screen Recording permission circuit-breaker (stops repeated OS popups), **Start at Login** (`SMAppService.mainApp`), and the `snapswitch-probe` diagnostic CLI.

## SnapSwitch vs. AltTab

See the [measured comparison](Benchmarks/BUILD-10.md) for fullscreen transitions, focus timing and process resource use.

| Feature | SnapSwitch | AltTab (`alt-tab-macos`) |
| --- | --- | --- |
| License | All Rights Reserved — Source-Available ([LICENSE](LICENSE)), zero GPL code | GPL-3.0 |
| Tech stack | Swift 6 + programmatic AppKit | Swift + AppKit |
| Instant Space jump (no slide animation) | Built-in (macOS 27 IOHID + legacy fallback) | [Space animation discussion](https://github.com/lwouis/alt-tab-macos/issues/5555) |
| Global `⌘Tab` override | `HID`-level event tap (`⌘Tab`, optional `⌥Tab` / `⌃Tab`) | Supported |
| Backward step | **`Shift` alone** or `Shift+Tab` | Configurable previous-window shortcut |
| Direct number jump (`1`–`9`) | Stable pins and automatic number badges | Configurable shortcuts |
| High-res window Peek (hold `E` / `` ` `` / `Space`) | Built-in (`1440 px` floating panel) | [Full-size preview of the selected window](https://alt-tab.app/features) |
| In-switcher actions (`W` / `Q` / `H` / `M`) | Built-in with fullscreen validation & beep | Built-in |
| Start at Login | Built-in (`SMAppService.mainApp`) | Built-in |
| Maturity, localization & broad macOS support | macOS 15+, Apple Silicon `arm64` | Very mature, broad OS & language coverage |

*Factual comparison based on publicly available behavior of `alt-tab-macos`. SnapSwitch is an independent project and is not affiliated with or derived from AltTab.*

## Requirements

- macOS 15+ (tested on macOS 27.3.1 `arm64`)
- Swift 6+ / Xcode Command Line Tools for source builds only (`xcode-select --install`)
- **Accessibility** permission (required for `HID`-level `⌘Tab` / `⌥Tab` interception and raising windows)
- **Screen Recording** permission (optional — only needed for live window thumbnails and Peek)

## Quick Start

### Download v1.1.3 for Apple Silicon
[Download the DMG](https://github.com/harshwardhangalande/SnapSwitch/releases/download/v1.1.3/SnapSwitch-1.1.3-arm64.dmg) · [Download the ZIP](https://github.com/harshwardhangalande/SnapSwitch/releases/download/v1.1.3/SnapSwitch-1.1.3-arm64.zip) · [SHA-256 checksums](https://github.com/harshwardhangalande/SnapSwitch/releases/download/v1.1.3/SHA256SUMS.txt) · [Release notes](https://github.com/harshwardhangalande/SnapSwitch/releases/tag/v1.1.3)

1. Quit any running copy of SnapSwitch from the menu bar.
2. Open the DMG and drag SnapSwitch to Applications, or unzip the archive and move the app there.
3. Open SnapSwitch from Applications. Grant Accessibility for switching and optionally Screen Recording for previews. After upgrading, check both permissions again if switching or previews stop working.

The public packages are ad-hoc signed and have not been notarized by Apple. macOS may block the first launch. Check the release source and checksum before deciding whether to open the app. You can also build from source below.

### Build from source

#### 1. Create a Local Dev Signing Cert (Recommended, One-Time)
Ad-hoc signed (`-`) rebuilds change the binary hash (`cdhash`), causing macOS to re-ask for Accessibility and Screen Recording on every build. Run once so permissions stay sticky (and `SMAppService` Launch at Login has a proper signature):

```zsh
./scripts/setup-dev-cert.sh
```

### 2. Build & Launch
```zsh
./scripts/build-app.sh --release
pkill -x SnapSwitch; open dist/Release.noindex/SnapSwitch.app
```

Debug builds use `dist/Development.noindex/SnapSwitch.app` and identify themselves as `1.1.3-dev` in diagnostics. To launch a debug build, use the dev loop script.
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
SNAPSWITCH_BENCHMARK=1 swift test -c release --no-parallel --filter Benchmark
```

The metadata benchmark times a full scan and layout versus cached selection validation on open windows. The workload benchmark times selection, pin matching and search across 10, 30 and 60 synthetic windows. Both print timing statistics without titles, take no screenshots and leave focus unchanged.

For live ⌘Tab comparisons and reproducible resource measurements, see the [benchmark guide](Benchmarks/README.md).

For real switches, **Settings → Copy Diagnostics** includes median and 95th percentile timing across up to 100 confirmed switches in the running process. Timing starts when the keyboard event tap receives the modifier release and ends after focus confirmation. Clicks, number jumps, cancelled operations and failed activations are excluded. Restart between scenarios to isolate samples. Check the last activation status for failures.

## Packaging & Notarization

`scripts/package-dmg.sh` provides a release pipeline template using `codesign --options runtime`, `xcrun notarytool`, `xcrun stapler`, and `hdiutil` to produce a notarized `.dmg`. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for permissive attributions.

## License & Publishing Notes
- Licensed under [LICENSE](LICENSE) (All Rights Reserved — Source-Available; personal local builds allowed, no redistribution).
- GitHub Pages publishes the comparison site from `main` in `/docs`.
