// Opt-in local benchmark. This executable never ships with SnapSwitch.
import AppKit
import ApplicationServices

@MainActor
final class SpaceObserver {
    var changedAt: UInt64?
}

@MainActor
struct Trial {
    let dir = Bundle.main.bundleURL.deletingLastPathComponent()
    let workspace = NSWorkspace.shared
    var clients: [NSRunningApplication] = []
    var samples: [Double] = []
    var spaceSamples: [Double?] = []
    var visualSamples: [Double] = []
    var frameCounts: [Int] = []
    let mode: String
    let count: Int
    let load: Int

    func tick() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
    func wait(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
    func front() -> pid_t { workspace.frontmostApplication?.processIdentifier ?? -1 }
    func stamp(_ letter: String) -> (Int, UInt64)? {
        let url = dir.appendingPathComponent("Switch Target \(letter).key")
        guard let parts = try? String(contentsOf: url, encoding: .utf8).split(separator: " "),
              parts.count == 2, let n = Int(parts[0]), let time = UInt64(parts[1]) else { return nil }
        return (n, time)
    }
    func safe() -> Bool {
        CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskCommand, .maskControl, .maskShift, .maskAlternate]).isEmpty
    }

    // Post one chord only. Create every event before posting the modifier down.
    func chord() -> UInt64? {
        guard safe(), let source = CGEventSource(stateID: .privateState),
              let cmd = CGEvent(keyboardEventSource: source, virtualKey: 55, keyDown: true),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 48, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 48, keyDown: false),
              let release = CGEvent(keyboardEventSource: source, virtualKey: 55, keyDown: false)
        else { return nil }
        cmd.flags = .maskCommand
        down.flags = .maskCommand
        up.flags = .maskCommand
        release.flags = []
        cmd.post(tap: .cghidEventTap)
        usleep(8000)
        down.post(tap: .cghidEventTap)
        usleep(12000)
        up.post(tap: .cghidEventTap)
        usleep(8000)
        let time = tick()
        release.post(tap: .cghidEventTap)
        return time
    }

    mutating func launch(_ letter: String, _ windows: Int) throws {
        let url = dir.appendingPathComponent("Switch Target \(letter).app")
        guard let id = Bundle(url: url)?.bundleIdentifier, id == "org.snapswitch.benchmark.target\(letter)",
              NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else {
            throw Failure("Fixture missing or already running")
        }
        let config = NSWorkspace.OpenConfiguration()
        let full = (mode == "fullscreen" || mode == "visual") && letter == "B"
        config.arguments = [full ? "fullscreen" : "desktop", mode == "visual" ? "markers" : "plain", String(windows)]
        config.activates = true
        var launched: NSRunningApplication?
        let opening = tick()
        workspace.openApplication(at: url, configuration: config) { app, _ in
            DispatchQueue.main.async { launched = app }
        }
        let deadline = tick() + 8_000_000_000
        while launched == nil && tick() < deadline { wait(0.01) }
        guard let app = launched else { throw Failure("Fixture launch failed") }
        clients.append(app)
        func ready() -> Bool {
            guard front() == app.processIdentifier, let (key, time) = stamp(letter) else { return false }
            return key == 1 && time >= opening
        }
        while !ready() && tick() < deadline { wait(0.025) }
        guard ready() else { throw Failure("Fixture \(letter) failed to activate, key \(stamp(letter)?.0 ?? -1), front \(front() == app.processIdentifier)") }
        wait(full ? 2.5 : 1.6)
        guard ready() else { throw Failure("Fixture \(letter) lost initial key window") }
        if full {
            var value: CFTypeRef?
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            guard AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &value) == .success,
                  let window = value, CFGetTypeID(window) == AXUIElementGetTypeID(),
                  AXUIElementCopyAttributeValue(window as! AXUIElement, "AXFullScreen" as CFString, &value) == .success,
                  (value as? Bool) == true else { throw Failure("Fullscreen unavailable") }
        }
    }

    // The only AX write used by this harness is minimizing fixture A's sole window.
    func minimizeTarget() throws {
        let process = AXUIElementCreateApplication(clients[0].processIdentifier)
        let key = kAXMinimizedAttribute as CFString
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(process, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], windows.count == 1,
              AXUIElementSetAttributeValue(windows[0], key, kCFBooleanTrue) == .success
        else { throw Failure("Cannot minimize fixture A") }
        wait(0.85)
        guard AXUIElementCopyAttributeValue(windows[0], key, &value) == .success,
              value as? Bool == true else { throw Failure("Fixture did not minimize") }
    }

    mutating func run() throws {
        let original = workspace.frontmostApplication
        defer {
            let canRestore = clients.contains { $0.processIdentifier == front() }
            for client in clients { _ = client.terminate() }
            if canRestore { _ = original?.activate() }
        }
        try launch("A", mode == "sibling" ? 2 : load - 1)
        if mode != "sibling" { try launch("B", 1) }
        // Time the first macOS Space notification separately from window focus.
        let observer = SpaceObserver()
        let center = workspace.notificationCenter
        let token = center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                       object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                if observer.changedAt == nil { observer.changedAt = DispatchTime.now().uptimeNanoseconds }
            }
        }
        defer { center.removeObserver(token) }
        let probe = mode == "visual" ? FrameProbe() : nil
        defer { probe?.stop() }
        if let probe {
            var started = false
            var failed = false
            let startup = Task { @MainActor in
                do { try await probe.begin(); started = true }
                catch { failed = true }
            }
            let deadline = tick() + 8_000_000_000
            while !started && !failed && tick() < deadline { wait(0.02) }
            guard started else { startup.cancel(); throw Failure("Display stream unavailable") }
            let until = tick() + 3_000_000_000
            while !probe.arm(source: 1) && tick() < until { wait(0.05) }
            wait(0.2)
        }
        let warmups = 2
        var current = clients.count - 1
        for i in 0..<(warmups + count) {
            guard front() == clients[current].processIdentifier, safe() else { throw Failure("Interrupted") }
            let target = clients.count == 1 ? 0 : 1-current
            let letter = target == 0 ? "A" : "B"
            let expected = mode == "sibling" && i % 2 == 0 ? 2 : 1
            if mode == "minimized" && target == 0 {
                try minimizeTarget()
                guard front() == clients[current].processIdentifier else { throw Failure("Interrupted") }
            }
            if let probe, !probe.arm(source: current) { throw Failure("Source marker missing \(probe.diagnosis)") }
            observer.changedAt = nil
            guard let start = chord() else { throw Failure("Input unavailable") }
            var result: Double?
            while tick() - start < 1_800_000_000 {
                wait(0.002)
                if front() == clients[target].processIdentifier, let (n,end) = stamp(letter), end >= start {
                    guard n == expected else {
                        wait(0.5)
                        throw Failure("Wrong window \(letter)\(n), expected \(expected), settled \(stamp(letter)?.0 ?? -1), step \(i)")
                    }
                    result = Double(end - start) / 1e6
                    break
                }
            }
            guard let ms = result else {
                let records = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
                let owned = records.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == clients[target].processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 0 }
                throw Failure("CG windows \(owned.count) on screen \(owned.filter { ($0[kCGWindowIsOnscreen as String] as? Bool) == true }.count). No matching key-window event at step \(i), expected \(letter)\(expected), front target \(front() == clients[target].processIdentifier), last window \(stamp(letter)?.0 ?? -1)")
            }
            current = target
            wait(mode == "fullscreen" || mode == "visual" ? 0.85 : mode == "rapid" ? 0.08 : 0.32)
            guard front() == clients[target].processIdentifier, stamp(letter)?.0 == expected else {
                throw Failure("Unstable focus")
            }
            if let probe {
                guard let (elapsed, frames) = probe.settled(start: start, target: target) else {
                    throw Failure("Final marker missing \(probe.diagnosis)")
                }
                if i >= warmups {
                    visualSamples.append(elapsed)
                    frameCounts.append(frames)
                }
            }
            if i >= warmups {
                samples.append(ms)
                if mode == "fullscreen" {
                    spaceSamples.append(observer.changedAt.flatMap { $0 >= start ? Double($0 - start) / 1e6 : nil })
                }
            }
        }
    }

    struct Failure: Error {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
app.finishLaunching()
let args = Array(CommandLine.arguments.dropFirst())
let dir = Bundle.main.bundleURL.deletingLastPathComponent()
let report = dir.appendingPathComponent("result.txt")
func write(_ message: String) {
    try? Data((message + "\n").utf8).write(to: report, options: .atomic)
}
if args == ["request-screen"] {
    if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
    write("screen=\(CGPreflightScreenCaptureAccess())")
    exit(0)
}
if args == ["permissions"] {
    write("AX=\(AXIsProcessTrusted()) post=\(CGPreflightPostEventAccess()) screen=\(CGPreflightScreenCaptureAccess()) displays=\(NSScreen.screens.count)")
    exit(0)
}
if args == ["request"] {
    let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(prompt)
}
let trusted = AXIsProcessTrusted()
let canPost = CGPreflightPostEventAccess()
guard trusted && canPost else {
    write("Permission required for \(Bundle.main.bundlePath) AX=\(trusted) post=\(canPost)")
    exit(2)
}
guard args.count == 3, ["desktop","fullscreen","sibling","rapid","minimized","visual"].contains(args[0]),
      let n = Int(args[1]), (1...1000).contains(n), let load = Int(args[2]), (2...60).contains(load),
      args[0] == "desktop" || load == 2 else {
    write("Ready")
    exit(0)
}
write("Running")
MainActor.assumeIsolated {
    var trial = Trial(mode: args[0], count: n, load: load)
    var status = "OK"
    do { try trial.run() } catch { status = "STOP \(error)" }
    let spaces = trial.spaceSamples.map { $0.map { String($0) } ?? "null" }.joined(separator: ",")
    write("\(args) \(status) n=\(trial.samples.count) space_ms=[\(spaces)] visual_ms=\(trial.visualSamples) frames=\(trial.frameCounts) ms=\(trial.samples)")
}
