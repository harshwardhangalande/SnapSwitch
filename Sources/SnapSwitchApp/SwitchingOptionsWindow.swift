import AppKit
import SwiftUI
import SnapSwitchCore

@MainActor
final class SwitchingOptionsWindow: NSObject, NSWindowDelegate {
    private let model: OptionsModel
    private let window: NSWindow

    init(controller: SnapSwitchController) {
        let model = OptionsModel(controller: controller)
        self.model = model
        let host = NSHostingController(rootView: SwitchingOptionsView(model: model))
        window = NSWindow(contentViewController: host)
        super.init()
        window.title = "SnapSwitch • Switching Options"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(host.view.fittingSize)
        window.center()
        controller.onOptionsChanged = { [weak model] in model?.reload() }
    }

    func show() {
        model.controller.refreshWindowsNow()
        model.reload()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) { model.stopRecording() }
    func windowWillClose(_ notification: Notification) { model.stopRecording() }
}

private enum Recording: Equatable {
    case profile, action(ActionKey)
}

@MainActor @Observable
private final class OptionsModel {
    let controller: SnapSwitchController
    var options: SwitchingOptions
    var windows: [WindowItem] = []
    var apps: [String: String] = [:]
    var recording: Recording?
    var message = ""
    var selectedApp = ""
    var newFilter = ProfileFilter.app

    init(controller: SnapSwitchController) {
        self.controller = controller
        options = controller.config.options
    }

    func reload() {
        options = controller.config.options
        windows = controller.availableWindows
        var names = apps
        for running in NSWorkspace.shared.runningApplications where running.activationPolicy == .regular {
            if let id = running.bundleIdentifier { names[id] = running.localizedName ?? id }
        }
        for id in options.rules.keys where names[id] == nil { names[id] = id }
        apps = names
        if selectedApp.isEmpty { selectedApp = sortedIDs.first ?? "" }
    }

    var sortedIDs: [String] { apps.keys.sorted { (apps[$0] ?? $0).localizedStandardCompare(apps[$1] ?? $1) == .orderedAscending } }

    func change(_ edit: (inout SwitchingOptions) -> Void) {
        var config = controller.config
        edit(&config.options)
        if let error = config.options.conflict(with: config.primaryBindings) {
            message = error
            return
        }
        message = ""
        controller.updateConfig(config)
    }

    func binding<T>(_ key: WritableKeyPath<SwitchingOptions, T>) -> Binding<T> {
        Binding(get: { self.options[keyPath: key] }, set: { value in self.change { $0[keyPath: key] = value } })
    }

    func rule<T>(_ key: WritableKeyPath<ApplicationRule, T>) -> Binding<T> {
        let id = selectedApp
        return Binding(get: { (self.options.rules[id] ?? ApplicationRule())[keyPath: key] }, set: { value in
            self.change {
                $0.rules[id, default: ApplicationRule()][keyPath: key] = value
                if $0.rules[id] == ApplicationRule() { $0.rules[id] = nil }
            }
        })
    }

    func chooseApplication() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        guard picker.runModal() == .OK, let url = picker.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        apps[id] = url.deletingPathExtension().lastPathComponent
        selectedApp = id
    }

    func assign(_ pin: WindowPin, slot: Int) {
        change { options in
            for index in options.pins.indices {
                if let old = options.pins[index], pin.bundleID == old.bundleID && pin.titleDigest == old.titleDigest {
                    options.pins[index] = nil
                }
            }
            options.pins[slot] = pin
        }
    }

    func record(_ mode: Recording) {
        if recording == mode { stopRecording(); return }
        guard controller.canRecord else { message = "Grant Accessibility in Settings to record a shortcut."; return }
        message = ""
        recording = mode
        controller.onRecordedKey = { [weak self] key, raw in self?.accept(key, raw) }
        controller.setRecordingShortcut(true)
    }

    func stopRecording() {
        controller.setRecordingShortcut(false)
        controller.onRecordedKey = nil
        recording = nil
    }

    func accept(_ key: UInt16, _ raw: UInt64) {
        guard let mode = recording else { return }
        stopRecording()
        if key == 53 { return }
        let label = controller.keyLabel(key)
        guard !label.isEmpty else { message = "Choose a letter, punctuation key or Tab."; return }
        let flags = CGEventFlags(rawValue: raw)
        let modifiers = flags.intersection([.maskCommand, .maskAlternate, .maskControl])
        guard !flags.contains(.maskShift) else { message = "Shift is reserved for reverse switching."; return }
        switch mode {
        case .profile:
            let prefix = (modifiers.contains(.maskControl) ? "⌃" : "") + (modifiers.contains(.maskAlternate) ? "⌥" : "") + (modifiers.contains(.maskCommand) ? "⌘" : "")
            let binding = HotkeyBinding(keyCode: key, modifierFlagsRawValue: modifiers.rawValue, displayLabel: prefix + label)
            change { $0.profiles.append(SwitchProfile(binding, newFilter)) }
        case let .action(action):
            guard modifiers.isEmpty else { message = "Press a single key without modifiers."; return }
            change { $0.actionKeys[action.rawValue] = key }
        }
    }
}

private struct SwitchingOptionsView: View {
    @Bindable var model: OptionsModel

    var body: some View {
        VStack(spacing: 8) {
            TabView {
                pins.tabItem { Label("Pins", systemImage: "pin") }
                shortcuts.tabItem { Label("Shortcuts", systemImage: "keyboard") }
                rules.tabItem { Label("App Rules", systemImage: "app.badge") }
                previews.tabItem { Label("Previews", systemImage: "rectangle.grid.2x2") }
            }
            HStack {
                if model.recording != nil {
                    Text("Press a key now. Esc cancels.").foregroundStyle(Color.accentColor)
                    Button("Cancel") { model.stopRecording() }
                } else if !model.message.isEmpty {
                    Text(model.message).foregroundStyle(.orange)
                } else {
                    Text("Changes save automatically.").foregroundStyle(.secondary)
                }
                Spacer()
            }.font(.callout).frame(height: 26)
        }
        .padding(16).frame(width: 640, height: 570)
    }

    private var pins: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Hold your switcher shortcut and press 1–9. Drag numbers to swap slots.").font(.callout)
            Text("Accent badges mark pins. Pin a window from the switcher with \(model.controller.keyLabel(model.options.key(.pin))).")
                .foregroundStyle(.secondary).font(.caption)
            ScrollView {
                ForEach(0..<9, id: \.self) { slot in
                    pinRow(slot)
                    if slot < 8 { Divider() }
                }
            }
            Text("Window pins reconnect by unique title. App pins use the most recent available window.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding()
    }

    private func pinRow(_ slot: Int) -> some View {
        let pin = model.options.pins[slot]
        return HStack(spacing: 10) {
            Text("\(slot + 1)").monospacedDigit().bold().frame(width: 26, height: 26)
                .background(pin == nil ? Color.secondary.opacity(0.12) : Color.accentColor.opacity(0.23), in: RoundedRectangle(cornerRadius: 7))
                .draggable("snapswitch-slot-\(slot)")
            Menu {
                Menu("Application") {
                    ForEach(model.sortedIDs, id: \.self) { id in
                        Button(model.apps[id] ?? id) { model.assign(WindowPin(bundleID: id, name: model.apps[id] ?? id), slot: slot) }
                    }
                    Divider()
                    Button("Choose Application…") {
                        let previous = model.selectedApp
                        model.selectedApp = ""
                        model.chooseApplication()
                        let id = model.selectedApp
                        if !id.isEmpty { model.assign(WindowPin(bundleID: id, name: model.apps[id] ?? id), slot: slot) }
                        else { model.selectedApp = previous }
                    }
                }
                Menu("Open window") {
                    ForEach(model.windows) { item in
                        if let id = item.bundleIdentifier, !item.title.isEmpty {
                            Button("\(item.appName) — \(item.title)") {
                                model.assign(WindowPin(bundleID: id, name: item.appName, title: item.title), slot: slot)
                            }
                        }
                    }
                }
            } label: {
                Text(pin.map { $0.name + ($0.isWindow ? " · Window" : "") } ?? "Assign…").lineLimit(1)
            }.frame(width: 180)
            if let pin {
                TextField("Nickname", text: Binding(get: { model.options.pins[slot]?.nickname ?? "" },
                    set: { text in model.change { $0.pins[slot]?.nickname = text } }))
                if !pin.isWindow {
                    Toggle("Launch", isOn: Binding(get: { model.options.pins[slot]?.launchIfClosed ?? false },
                        set: { enabled in model.change { $0.pins[slot]?.launchIfClosed = enabled } }))
                        .help("Open this app if it isn’t running when you press its number.")
                }
                Button { model.change { $0.pins[slot] = nil } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.plain).help("Remove pin")
            }
            Spacer(minLength: 0)
        }
        .frame(height: 32).contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            guard let value = items.first, let source = (0..<9).first(where: { value == "snapswitch-slot-\($0)" }) else { return false }
            model.change { $0.pins.swapAt(source, slot) }
            return true
        }
    }

    private var shortcuts: some View {
        Form {
            Section("Switching shortcuts") {
                LabeledContent("Default scope", value: model.controller.config.hotkeySummaryLabel)
                Toggle("Use Shift + Tab to go back instead of Shift alone", isOn: model.binding(\.standardReverse))
                ForEach(Array(model.options.profiles.enumerated()), id: \.offset) { index, profile in
                    HStack {
                        Text(profile.binding.displayLabel).bold()
                        Spacer()
                        Text(profile.filter.rawValue)
                        Button("Remove") { model.change { $0.profiles.remove(at: index) } }
                    }
                }
                HStack {
                    Picker("New shortcut", selection: $model.newFilter) {
                        ForEach(ProfileFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Button("Record…") { model.record(.profile) }
                }
                Text("Use ⌘, ⌥ or ⌃ with a key. Check other apps and macOS for global conflicts.").font(.caption).foregroundStyle(.secondary)
            }
            Section("While switching") {
                ForEach(ActionKey.allCases, id: \.self) { action in
                    LabeledContent(action.rawValue) {
                        Button(model.recording == .action(action) ? "Listening…" : model.controller.keyLabel(model.options.key(action))) {
                            model.record(.action(action))
                        }.frame(minWidth: 55)
                    }
                }
                Button("Reset action keys") { model.change { $0.actionKeys.removeAll() } }
                Text("Search by title, nickname or app. Try @safari, #2, /min or /full. Esc clears search.").font(.caption)
            }
        }.formStyle(.grouped)
    }

    private var rules: some View {
        Form {
            Section("Application") {
                HStack {
                    Picker("Apply to", selection: $model.selectedApp) {
                        ForEach(model.sortedIDs, id: \.self) { id in Text(model.apps[id] ?? id).tag(id) }
                    }
                    Button("Browse…") { model.chooseApplication() }
                }
                Text(model.selectedApp).font(.caption).foregroundStyle(.secondary)
            }
            Section("Windows") {
                Picker("Show", selection: model.rule(\.grouping)) {
                    ForEach(AppGrouping.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Skip on a quick tap", isOn: model.rule(\.skipQuick))
                Toggle("Never capture previews or Peek", isOn: model.rule(\.noCapture))
            }.disabled(model.selectedApp.isEmpty)
            Section("When this app is active") {
                Toggle("Pass shortcuts through to the app", isOn: model.rule(\.passThrough))
                Toggle("Pass through only in full screen", isOn: model.rule(\.passThroughFullscreen))
                    .disabled(model.options.rules[model.selectedApp]?.passThrough == true)
                Text("Useful for games, virtual machines and remote desktops.").font(.caption).foregroundStyle(.secondary)
                Button("Reset this app") { model.change { $0.rules[model.selectedApp] = nil } }
            }.disabled(model.selectedApp.isEmpty)
        }.formStyle(.grouped)
    }

    private var previews: some View {
        Form {
            Section("Thumbnail grid") {
                Toggle("Adapt to the number of windows", isOn: model.binding(\.adaptive))
                Text("Enlarge previews for a few windows and fit more cards when the desktop gets busy.").foregroundStyle(.secondary)
                Stepper("Base preview height  ·  \(model.options.previewHeight) pt", value: model.binding(\.previewHeight), in: 80...200, step: 8)
                Stepper("Maximum visible rows  ·  \(model.options.rowLimit)", value: model.binding(\.rowLimit), in: 1...6)
                Button("Restore original size") { model.change { $0.adaptive = false; $0.previewHeight = 112; $0.rowLimit = 3 } }
            }
        }.formStyle(.grouped)
    }
}
