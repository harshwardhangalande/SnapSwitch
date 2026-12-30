import AppKit

struct DockApplication {
    let pid: pid_t
    let name: String
    let bundleID: String?
    let launched: Date
    let hidden: Bool

    @MainActor static func running() -> [DockApplication] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app.isFinishedLaunching, !app.isTerminated,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let name = app.localizedName, let launched = app.launchDate else { return nil }
            return DockApplication(pid: app.processIdentifier, name: name, bundleID: app.bundleIdentifier,
                                   launched: launched, hidden: app.isHidden)
        }
    }

    // Check owners before scope, hidden/minimized and profile filters are applied.
    static func icons(_ apps: [DockApplication], owners: Set<pid_t>, windows: [WindowItem],
                      config: SwitcherConfig) -> [WindowItem] {
        var taken = Set(windows.map(\.id))
        var represented = owners.union(windows.map(\.pid))
        var bundles = Set(apps.compactMap { owners.contains($0.pid) ? $0.bundleID : nil })
        var result: [WindowItem] = []
        for app in apps.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            guard app.pid > 0, !app.hidden || config.includeHiddenApps,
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

    // Opening an existing app delivers its standard reopen event, like clicking the Dock.
    @MainActor static func reopen(_ item: WindowItem) {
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
