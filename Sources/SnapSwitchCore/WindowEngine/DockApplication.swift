import AppKit

struct DockApplication {
    let pid: pid_t
    let name: String
    let bundleID: String?
    let launched: Date?
    let hidden: Bool

    static let finderID = "com.apple.finder"

    @MainActor static func running() -> [DockApplication] {
        let workspace = NSWorkspace.shared
        var apps = workspace.runningApplications.compactMap { app -> DockApplication? in
            guard app.activationPolicy == .regular, app.isFinishedLaunching, !app.isTerminated,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let name = app.localizedName, let launched = app.launchDate else { return nil }
            return DockApplication(pid: app.processIdentifier, name: name, bundleID: app.bundleIdentifier,
                                   launched: launched, hidden: app.isHidden)
        }
        // Finder has a permanent Dock entry, even when no process is registered.
        // Keep it launchable without launching it just to populate the switcher.
        if !apps.contains(where: { $0.bundleID == finderID }),
           let url = workspace.urlForApplication(withBundleIdentifier: finderID) {
            let name = FileManager.default.displayName(atPath: url.path)
            apps.append(DockApplication(pid: 0, name: (name as NSString).deletingPathExtension,
                                        bundleID: finderID, launched: nil, hidden: false))
        }
        return apps
    }

    // Check owners before scope, hidden/minimized and profile filters are applied.
    static func icons(_ apps: [DockApplication], owners: Set<pid_t>, windows: [WindowItem],
                      config: SwitcherConfig) -> [WindowItem] {
        var taken = Set(windows.map(\.id))
        var represented = owners.union(windows.map(\.pid))
        var bundles = Set(windows.compactMap(\.bundleIdentifier))
        bundles.formUnion(apps.compactMap { owners.contains($0.pid) ? $0.bundleID : nil })
        var result: [WindowItem] = []
        for app in apps.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            let finderLauncher = app.pid == 0 && app.bundleID == finderID && app.launched == nil
            guard finderLauncher || (app.pid > 0 && app.launched != nil),
                  !app.hidden || config.includeHiddenApps,
                  config.options.rules[app.bundleID ?? ""]?.grouping != .excluded,
                  represented.insert(app.pid).inserted else { continue }
            if let bundle = app.bundleID, !bundles.insert(bundle).inserted { continue }
            var key = WindowID.max - WindowID(app.pid)
            while !taken.insert(key).inserted { key &-= 1 }
            result.append(WindowItem(id: key, pid: app.pid, appName: app.name, bundleIdentifier: app.bundleID,
                                     title: "", bounds: .zero, spaceIDs: [], isHidden: app.hidden,
                                     applicationLaunchDate: app.launched))
        }
        return result
    }

    @MainActor static func resolve(_ item: WindowItem) -> NSRunningApplication? {
        guard let date = item.applicationLaunchDate, let app = NSRunningApplication(processIdentifier: item.pid),
              !app.isTerminated, app.activationPolicy == .regular, app.bundleIdentifier == item.bundleIdentifier,
              app.launchDate == date else { return nil }
        return app
    }

    @MainActor static func reopen(_ item: WindowItem, config: SwitcherConfig, preferredDesktop: SpaceID? = nil) async {
        guard item.isApplicationOnly, item.isFinderLauncher || resolve(item) != nil else { return }
        var env = WindowActivator.Environment()
        env.activeSpace = SkyLightBridge.globalActiveSpaceID
        await reopenOnDesktop(config: config, environment: env, preferredDesktop: preferredDesktop) {
            // Resolve the original process again after the jump. It may have quit.
            sendReopen(item)
        }
    }

    // A windowless icon has no real WindowServer ID. From fullscreen, land on
    // a regular desktop before even unhiding the app, or macOS starts a slide.
    @MainActor static func reopenOnDesktop(config: SwitcherConfig, environment env: WindowActivator.Environment,
                                          preferredDesktop: SpaceID? = nil, open: () -> Void) async {
        guard !Task.isCancelled else { return }
        if WindowActivationStrategy.resolve(for: config) == .instantSpaceJumpThenRaise,
           case let .step(direction, count, display, target) = desktopJump(environment: env, preferred: preferredDesktop) {
            do {
                _ = try await env.jump(direction, count, target, display, config.spaceBackendMode)
            } catch is CancellationError {
                return
            } catch {
                // A failed swipe or settle timeout still gets one native reopen.
            }
        }
        guard !Task.isCancelled else { return }
        open()
    }

    @MainActor private static func desktopJump(environment env: WindowActivator.Environment, preferred: SpaceID?) -> SpaceNavigationPlan {
        let displays = env.displays()
        guard let active = env.activeSpace(),
              let display = displays.first(where: { $0.currentSpaceID == active }),
              let current = display.currentIndex, display.spaces[current].kind != .other,
              displays.count == 1 || env.cursorDisplay() == display.displayID else { return .stay }

        // A closed fullscreen Space can disappear. Only trust W's desktop
        // while it still exists as a normal desktop on this same display.
        let desktops = display.spaces.indices.filter { display.spaces[$0].kind == .desktop }
        if let preferred, desktops.contains(where: { display.spaces[$0].id == preferred }) {
            return SpaceNavigationPlanner.planJump(displays: [display], targetSpaceID: preferred)
        }
        guard display.spaces[current].kind == .fullScreen,
              let nearest = desktops.min(by: { abs($0 - current) < abs($1 - current) }) else { return .stay }
        return SpaceNavigationPlanner.planJump(displays: [display], targetSpaceID: display.spaces[nearest].id)
    }

    // Opening an existing app delivers its standard reopen event, like clicking the Dock.
    @MainActor private static func sendReopen(_ item: WindowItem) {
        if item.isFinderLauncher {
            // Launching Finder alone can leave only the desktop visible.
            NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser)
            return
        }
        guard let app = resolve(item) else { return }
        if app.isHidden { app.unhide() }
        guard let url = app.bundleURL else { _ = app.activate(); return }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = true
        options.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: options) { _, error in
            if error != nil {
                Task { @MainActor in _ = resolve(item)?.activate() }
            }
        }
    }
}
