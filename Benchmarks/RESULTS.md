# SnapSwitch 1.1.1 build 4 — local benchmark

Apple M1, 8 GB, macOS 27.3.1 (26C91), one display, on battery. The local candidate was tested separately from installed SnapSwitch 1.1.0 and AltTab 11.12.0. Both third-party switchers were closed for native macOS. AltTab used Command as its hold shortcut. The harness checked the process path and presence of an enabled key-down event tap for each third-party switcher. It did not instrument the third-party app to prove consumption of each event.

## Command release to target window focus

Each cell gives the **median / p95 in milliseconds**. Lower is faster. The p95 uses the nearest rank. The [296 individual samples](trials.csv) include two fullscreen runs per switcher. The [benchmark guide](README.md) explains how to reproduce these measurements.

| Switcher | Desktop, 24 | Rapid, 30 | Desktop ↔ fullscreen, 20 |
|---|---:|---:|---:|
| SnapSwitch 1.1.1 | 10.36 / 13.73 | 6.22 / 17.34 | 51.12 / 59.47 |
| SnapSwitch 1.1.0 | 10.43 / 13.99 | 6.19 / 11.41 | 53.17 / 60.36 |
| AltTab 11.12.0 | 9.20 / 11.38 | 4.35 / 17.36 | 12.14 / 15.71 |
| macOS 27.3.1 | 8.31 / 10.25 | 6.24 / 10.70 | 11.09 / 14.97 |

Version 1.1.1 had nearly identical desktop and rapid medians to 1.1.0. The fullscreen focus median was about 2 ms lower. Rapid p95 was about 6 ms higher. With only 30 observations that percentile depends on the second-slowest sample. This warrants a longer repeat before claiming a speed improvement. Native macOS had the fastest median desktop focus, and AltTab had the fastest rapid median.

### What the clock measures

The clock starts immediately before posting Command release and stops at the target process's own key-window notification. The runner verifies the expected frontmost process and exact key window after a settling interval. The rapid scenario waits 80 ms after confirmation before starting the next chord. For fullscreen runs the runner verified the second fixture's fullscreen flag. Each scenario had two uncounted warmups.

SnapSwitch attempts its instant Space jump before raising the window. The other apps can deliver focus while the transition is still visible. The separate Space notification probe in the repeat pass produced no usable timestamps. Empty cells in that CSV column mean unavailable. These measurements cannot rank the time until the slide animation ends or the first fully rendered frame appears.

### Run integrity

The first pass completed all three SnapSwitch 1.1.1 scenarios and all four fullscreen runs. Two desktop runs lacked a matching key event and two rapid runs failed fixture startup. A later native desktop attempt failed startup and a retry stopped on loss of focus. All six incomplete runs recorded zero measured samples and were excluded. The remaining scenarios were repeated with a longer fixture startup wait and a free keyboard. All reported runs completed with the expected windows. The sample excludes warmups and cannot establish a failure rate for ordinary use.

## Fresh-launch resource sample

Each process ran alone as the third-party switcher, with four seconds to start and about 20 seconds of sampling. The Dock sample was taken with both third-party switchers closed. CPU is relative to one logical core. Memory is physical footprint in MiB. Power is the kernel's estimate for that process.

| Process | CPU | Mean MiB | Peak MiB | Interrupt wakeups/s | Estimated mW |
|---|---:|---:|---:|---:|---:|
| SnapSwitch 1.1.1 | 0.425% | 30.97 | 31.14 | 0.50 | 0.681 |
| SnapSwitch 1.1.0 | 0.951% | 30.81 | 31.06 | 0.85 | 2.223 |
| AltTab 11.12.0 | 0.153% | 34.19 | 35.13 | 1.84 | 0.181 |
| Dock, for context | 0.006% | 32.99 | 33.03 | 0.10 | 0.008 |

The new build used less CPU and had fewer interrupt wakeups than 1.1.0 in this sample. Memory was essentially unchanged. AltTab used less CPU than either build. The sample is too short to establish battery impact. An earlier run with different process ages produced substantially higher totals, including 1.227% CPU for SnapSwitch 1.1.1 and 0.380% for AltTab. Dock does other work and macOS distributes switching across processes.

## Internal benchmarks

Release mode on the same Mac. Each synthetic workload used 500 samples per size after 10 warmups. Times below are medians in microseconds.

| Windows | Prior MRU reorder | New MRU promotion | Rules and selection | Pin lookup and search |
|---:|---:|---:|---:|---:|
| 10 | 2.4 | 0.2 | 3.8 | 97.7 |
| 30 | 5.9 | 0.3 | 8.3 | 281.6 |
| 60 | 11.1 | 0.5 | 15.5 | 554.0 |

The test compared both orders after every update. Savings on this operation are much smaller than typical variation in live switching. With six real windows and 50 samples, cached validation took 0.654 ms median and 1.287 ms p95. Full enumeration and layout took 4.319 ms median and 7.364 ms p95. This comparison isolates two existing code paths.

## Coverage

The release suite passed all 83 tests across 11 suites. The 1,000-cycle test simulated activation against 60 window records while exercising the actual input router, selection, MRU and activation logic. Other regressions cover delayed cancellation, lost input state, overlapping sleep reasons, reused window IDs, cache eviction and transient capture failures. Hardware sleep and wake, revoking permissions mid-session, external monitors and sustained battery use still need physical testing.
