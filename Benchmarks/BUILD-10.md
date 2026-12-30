# SnapSwitch v1.1.1 build 10 measurements

Apple M1, 8 GB, macOS 27.3.1, built-in display only. December 29–30, 2026. Each switcher ran separately. The [measurement guide](README.md) describes the standalone fixtures, permissions and timing method. The [1,228 individual samples](followup.csv) cover completed follow-up runs, including 196 switches on build 10. The SnapSwitch numbers in the CSV are build numbers within 1.1.1. The app was measured before ad hoc distribution signing. The [initial comparison](RESULTS.md) includes native and AltTab desktop tests and the installed 1.1.0 baseline.

## Desktop and rapid switching

Each cell shows median / nearest-rank p95 in milliseconds from Command release until the exact target window became key. The runner ignored two warmups and verified the frontmost process and window again after each switch. Desktop trials waited 320 ms between confirmation and the next chord. Rapid trials waited 80 ms.

| SnapSwitch build | Desktop, 24 | Rapid, 120 |
|---|---:|---:|
| 4 | 11.91 / 18.68 | 9.89 / 19.04 |
| 5 | 8.68 / 11.31 | 5.95 / 13.22 |
| 6 | 11.80 / 14.10 | 9.36 / 16.40 |
| 7 | 12.78 / 18.71 | 9.95 / 14.73 |
| 8 | 12.22 / 18.18 | 9.63 / 14.83 |
| 9 | 14.45 / 22.25 | 10.21 / 17.42 |
| 10 | 12.36 / 18.41 | 9.57 / 14.75 |

Rapid p95 was 4.29 ms lower on build 10 than on build 4, a 22.5% reduction. The desktop median was 0.45 ms higher. The earlier 30-switch sample on 1.1.0 recorded 11.41 ms rapid p95, so the longer run does not demonstrate a win over the installed version. These runs occurred at different times under varying desktop load.

The code now promotes a single window in place and coalesces refreshes during rapid switches. When live window membership confirms the current Space it skips a display-tree lookup. In a separate release test with 60 synthetic windows, median MRU update cost fell from 13.6 to 0.8 microseconds. On five live windows, 50 metadata samples per path gave a median of 1.092 ms for cached validation and 9.171 ms for a full scan and layout. These operations are only part of a switch.

## Desktop to fullscreen and back

Ten alternating switches per row, five in each direction. Focus and visual times use the same release timestamp. The visual column measures when six colored markers settled into position on the captured display strip. AppKit can report focus while a transition is still visible. A frame can also show the destination before AppKit delivers a key-window notification. Capture cadence and compositor timing limit accuracy. These measurements exclude physical display scanout.

| Switcher | Key-window focus, ms | Marker alignment, ms |
|---|---:|---:|
| macOS | 11.65 / 22.75 | 320.75 / 339.72 |
| AltTab 11.12.0 | 14.55 / 95.96 | 446.54 / 534.60 |
| SnapSwitch build 4 | 61.38 / 80.86 | 37.91 / 55.17 |
| SnapSwitch build 8 | 53.69 / 60.80 | 41.89 / 50.50 |
| SnapSwitch build 10 | 51.52 / 60.20 | 47.13 / 69.22 |

Build 10's captured markers reached their final position about 274 ms earlier than native macOS and 399 ms earlier than AltTab by median. Both competitors reported keyboard focus earlier. SnapSwitch build 4 had a lower median marker time than build 10. With ten trials per row the p95 is the slowest sample. Treat the comparison as directional. Only numerical results were saved from the display stream.

## Reliability checks

Build 10 passed each of the following runs. During an external app change, it checks the outgoing app's main window after refreshing Accessibility metadata. It corrects the previous selection only when the window belongs to the same app and Space and remains visible. The check runs outside the quick-tap path.

| Scenario | Recorded switches | Focus median / p95, ms |
|---|---:|---:|
| 10 windows | 8 | 11.90 / 13.92 |
| 30 windows | 8 | 12.98 / 15.52 |
| 60 windows | 8 | 12.45 / 24.80 |
| Same app, two windows | 10 | 6.92 / 12.71 |
| Restore minimized A | 4 | 24.86 / 31.54 |
| Return to B | 4 | 16.48 / 17.54 |

The load tests alternated the front document in a stack with a second app's single window. The minimized test alternated restores and ordinary returns, beginning with a restore. The median restore took 561.68 ms on build 8 and 24.86 ms on build 10. Both samples are small and measure focus only. They do not time completion of the Dock animation.

Earlier trials stopped on fixture startup failures, missed key events or an unexpected window. Build 5 also failed the 10-window case. Build 5 missed sibling focus, and builds 5–7 failed the minimized case. Builds 5–8 chose the wrong window in the 30- and 60-window cases. Build 9 passed with 60 windows but chose window 2 instead of 1 with 30. Its minimized fixture lost focus before the first chord. Times exclude incomplete runs, diagnostics and warmups. A small successful set cannot establish a failure rate.

The release suite passed 94 tests including a live windowless app reopen check. The test started an app with no open window, required one icon, sent the standard reopen event and required a single real window afterward. Monitor removal, access loss and the 1,000-switch stress loop used simulated events. Physical multi-display switching and live permission revocation remain unverified.

## Process counters over two minutes

The sampler measured each process separately after approximately 14 seconds of warmup. CPU is relative to one logical core. Memory is physical footprint. Some earlier samples included other desktop activity. The Dock row includes unrelated desktop work and excludes some macOS switching work. Power is a kernel estimate and cannot predict battery life.

| Process | CPU | Mean MiB | Peak MiB | Interrupt wakes/s | Estimated mW |
|---|---:|---:|---:|---:|---:|
| SnapSwitch build 4 | 0.969% | 32.39 | 33.33 | 0.84 | 3.582 |
| SnapSwitch build 5 | 0.298% | 30.08 | 30.08 | 0.26 | 0.674 |
| SnapSwitch build 10 | 0.543% | 30.98 | 31.08 | 0.27 | 1.437 |
| AltTab | 1.058% | 28.17 | 31.34 | 2.66 | 2.755 |
| Dock | 0.216% | 36.39 | 38.00 | 1.44 | 0.644 |
