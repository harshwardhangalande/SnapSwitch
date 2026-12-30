# Measuring SnapSwitch on macOS

[Build 10 comparison](BUILD-10.md) · [Original build 4 measurements](RESULTS.md)

## Core workloads

Run from the project root with two or more switchable windows open.

```zsh
SNAPSWITCH_BENCHMARK=1 swift test -c release --arch arm64 --no-parallel
```

The metadata test uses live window records. It compares a full rescan and layout with validation of a cached target. Both paths predate this patch. The synthetic benchmark compares the old and new most-recently-used (MRU) updates and checks that both produce the same order. It also times selection and search. The 1,000-cycle regression test injects a simulated activation environment. None of these tests measures user-visible latency.

## Live keyboard trials

The standalone runner switches between disposable AppKit windows. It never ships in SnapSwitch. Use a quiet session with no unsaved work in the foreground. The test changes focus, and fullscreen trials temporarily create a Space. Leave the mouse and keyboard alone until the run ends.

```zsh
BENCH_IDENTITY="Apple Development" zsh Benchmarks/build.sh
dir="$PWD/dist/Benchmark.noindex"
run_trial() {
    echo Starting > "$dir/result.txt"
    open -W -n -g "$dir/Switch Benchmark.app" --args "$@" && cat "$dir/result.txt"
}
run_trial request
run_trial check
```

Use an available local signing identity or omit BENCH_IDENTITY for ad hoc signing. Rebuilds can invalidate permission. Grant only Switch Benchmark the required permission in Privacy & Security. This Mac lists it under System & App Protection Override. Older systems may label it Accessibility. Continue only when the result is `Ready`. Remove that grant after testing.

For native macOS quit both switchers. For each other run start only the version being measured, configured for ⌘Tab, and verify its hotkey is active. Give each program time to start. Save result.txt after each run since the next run overwrites it.

```zsh
run_trial desktop 24 2
run_trial rapid 120 2
run_trial fullscreen 10 2
# Optional load tests with additional windows in the first test app
for n in 10 30 60; do run_trial desktop 8 "$n"; done
# Window-level switchers only, with one app and two windows
run_trial sibling 10 2
# Alternate restoring fixture A and returning to B
run_trial minimized 8 2
```

Arguments select the scenario, recorded trial count (1–1,000) and total fixture windows (2–60). Each run begins with two warmups. The runner sends a single ⌘Tab chord per switch. A monotonic timestamp immediately before posting Command release starts the interval. The target records the time of its own AppKit key-window notification before writing it to disk. The runner checks both the frontmost process and window number, then checks focus again after 320 ms on desktop, 80 ms in rapid mode or 850 ms for fullscreen. It stops on a mismatch or timeout. Treat STOP as a failed run and inspect the reason. Report only complete runs for latency. The separate space_ms field records a Space-change notification if one arrives during the fullscreen trial. Missing events are null. A foreground change can occur before the display finishes animating.

## Dock reopen check

Build the fixtures first, then run this separate opt-in integration test with the keyboard free.

```zsh
SNAPSWITCH_DOCK_TEST=1 swift test --arch arm64 --no-parallel --filter dockReopenIntegration
```

The test starts Switch Target A without a window. It checks the regular application list, verifies that its only entry is an icon and sends the same reopen request used by the switcher. After the fixture opens a window, the test requires one real window with no duplicate icon. The fixture is terminated at the end.

## Fullscreen frame timing

Run on one display. Keep the runner's keyboard access enabled. Only visual mode needs the extra Screen & System Audio Recording permission for Switch Benchmark. Its ScreenCaptureKit stream excludes audio and the pointer. No pixels are written to disk.

```zsh
run_trial request-screen
run_trial permissions
# Continue once AX, post and screen are all true
run_trial visual 10 2
```

Two test windows have red and blue halves in opposite orientations. A is on the desktop and B is fullscreen. The stream requests up to 120 frames/s of an eight-point strip through the display center. The probe checks six points across the strip on each complete frame, including two points three units either side of the marker boundary. A partially slid frame fails this alignment check. The probe accepts the first frame of the final uninterrupted sequence of target matches after Command release, allowing up to 850 ms after keyboard focus for the result to stabilize. The source marker must be present before each chord and the target must be present at the end. Missing matches fail the trial.

The visual_ms array uses the same monotonic timebase as the focus samples. Each timestamp comes from ScreenCaptureKit displayTime. The frames array counts complete buffers observed after release, including frames during the settling interval. Capture cadence, dropped frames, scaling and compositor timing limit precision. This measures marker alignment in captured frames. Measuring panel scanout would require separate hardware.

## Process resources

```zsh
clang -O2 Benchmarks/resources.c -o "$dir/resources"
sleep 14
"$dir/resources" 120 "$(pgrep -x SnapSwitch)"
```

Repeat separately with AltTab and Dock. CPU is a percentage of one logical core. The sampler records physical footprint at one-second intervals including the initial sample. Interrupt wakeups and estimated process power come from the kernel's process counters. They are sensitive to background activity. Dock includes unrelated desktop work and omits other macOS processes involved in switching. Do not use its totals to estimate the incremental cost of native ⌘Tab or battery life.
