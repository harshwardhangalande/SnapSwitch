import AppKit
import SnapSwitchCore

@MainActor
final class SettingsWindowController: NSWindowController {
    private weak var controller: SnapSwitchController?

    private let axStatusLabel = NSTextField(labelWithString: "")
    private let axButton = NSButton(title: "Open Settings", target: nil, action: nil)
    private let srStatusLabel = NSTextField(labelWithString: "")
    private let srButton = NSButton(title: "Open Settings", target: nil, action: nil)

    private let hotkeyPopup = NSPopUpButton()
    private let backendPopup = NSPopUpButton()
    private let scopePopup = NSPopUpButton()
    private let displayModePopup = NSPopUpButton()
    private let screenTargetPopup = NSPopUpButton()

    private let delaySlider = NSSlider(value: 0, minValue: 0, maxValue: 200, target: nil, action: nil)
    private let delayValueLabel = NSTextField(labelWithString: "0 ms")

    private let instantJumpCheckbox = NSButton(checkboxWithTitle: "Instant Space Jump (No Slide Animation)", target: nil, action: nil)
    private let badgesCheckbox = NSButton(checkboxWithTitle: "Show Space Badges", target: nil, action: nil)
    private let minimizedCheckbox = NSButton(checkboxWithTitle: "Include Minimized Windows", target: nil, action: nil)
    private let hiddenCheckbox = NSButton(checkboxWithTitle: "Include Hidden Apps", target: nil, action: nil)
    private let diagnosticLabel = NSTextField(labelWithString: "Ready")

    init(controller: SnapSwitchController) {
        self.controller = controller
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 520),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "SnapSwitch Settings"
        window.center()
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildUI()
        syncFromConfig()
        updatePermissions(controller.currentPermissions())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showWindowAndFocus() {
        syncFromConfig()
        if let controller {
            updatePermissions(controller.currentPermissions())
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func updatePermissions(_ status: PermissionStatus) {
        axStatusLabel.stringValue = status.accessibilityGranted ? "Granted" : "Required — Not Granted"
        axStatusLabel.textColor = status.accessibilityGranted ? .systemGreen : .systemOrange
        axButton.isHidden = status.accessibilityGranted

        srStatusLabel.stringValue = status.screenRecordingGranted ? "Granted" : "Optional (only for Thumbnails)"
        srStatusLabel.textColor = status.screenRecordingGranted ? .systemGreen : .secondaryLabelColor
    }

    func setDiagnosticMessage(_ message: String) {
        diagnosticLabel.stringValue = message
    }

    private func buildUI() {
        guard let contentView = window?.contentView else { return }

        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            root.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -18)
        ])

        // Permissions
        root.addArrangedSubview(sectionHeader("Permissions"))
        axButton.target = self
        axButton.action = #selector(openAccessibility)
        srButton.target = self
        srButton.action = #selector(openScreenRecording)
        root.addArrangedSubview(permissionRow(label: "Accessibility:", status: axStatusLabel, button: axButton))
        root.addArrangedSubview(permissionRow(label: "Screen Recording:", status: srStatusLabel, button: srButton))

        root.addArrangedSubview(separator())

        // Behavior
        root.addArrangedSubview(sectionHeader("Switching & Space Behavior"))

        hotkeyPopup.addItems(withTitles: ["⌥Tab (Windows-style)", "⌃Tab", "⌘Tab"])
        hotkeyPopup.target = self
        hotkeyPopup.action = #selector(settingsChanged)
        root.addArrangedSubview(labeledRow("Hotkey:", control: hotkeyPopup))

        backendPopup.addItems(withTitles: ["Auto (Recommended)", "Modern macOS 27 IOHID", "Legacy Dock Swipe", "Safe Fallback (Native Animation)"])
        backendPopup.target = self
        backendPopup.action = #selector(settingsChanged)
        root.addArrangedSubview(labeledRow("Space Engine:", control: backendPopup))

        scopePopup.addItems(withTitles: ["All Spaces", "Current Space Only", "Active Display Only"])
        scopePopup.target = self
        scopePopup.action = #selector(settingsChanged)
        root.addArrangedSubview(labeledRow("Window Scope:", control: scopePopup))

        instantJumpCheckbox.target = self
        instantJumpCheckbox.action = #selector(settingsChanged)
        root.addArrangedSubview(instantJumpCheckbox)

        delaySlider.target = self
        delaySlider.action = #selector(delayChanged)
        delaySlider.isContinuous = true
        delayValueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let delayStack = NSStackView(views: [delaySlider, delayValueLabel])
        delayStack.orientation = .horizontal
        delayStack.spacing = 8
        delaySlider.widthAnchor.constraint(equalToConstant: 200).isActive = true
        root.addArrangedSubview(labeledRow("Popup Delay:", control: delayStack))

        root.addArrangedSubview(separator())

        // Appearance
        root.addArrangedSubview(sectionHeader("Appearance"))

        displayModePopup.addItems(withTitles: ["Icons + Titles (Fastest)", "Icons + Titles + Live Thumbnails"])
        displayModePopup.target = self
        displayModePopup.action = #selector(displayModeChanged)
        root.addArrangedSubview(labeledRow("Display Style:", control: displayModePopup))

        screenTargetPopup.addItems(withTitles: ["Active Screen", "Screen with Mouse Cursor", "Main Menu Bar Screen"])
        screenTargetPopup.target = self
        screenTargetPopup.action = #selector(settingsChanged)
        root.addArrangedSubview(labeledRow("Show Switcher On:", control: screenTargetPopup))

        for box in [badgesCheckbox, minimizedCheckbox, hiddenCheckbox] {
            box.target = self
            box.action = #selector(settingsChanged)
            root.addArrangedSubview(box)
        }

        root.addArrangedSubview(separator())

        // Diagnostics
        let leftBtn = NSButton(title: "Test Jump ←", target: self, action: #selector(testLeft))
        let rightBtn = NSButton(title: "Test Jump →", target: self, action: #selector(testRight))
        let copyBtn = NSButton(title: "Copy Diagnostics", target: self, action: #selector(copyDiagnostics))
        let diagButtons = NSStackView(views: [leftBtn, rightBtn, copyBtn])
        diagButtons.orientation = .horizontal
        diagButtons.spacing = 8
        root.addArrangedSubview(diagButtons)

        diagnosticLabel.font = .systemFont(ofSize: 11)
        diagnosticLabel.textColor = .secondaryLabelColor
        diagnosticLabel.lineBreakMode = .byTruncatingMiddle
        root.addArrangedSubview(diagnosticLabel)
    }

    private func syncFromConfig() {
        guard let config = controller?.config else { return }

        switch config.hotkey.modifierFlagsRawValue {
        case CGEventFlags.maskControl.rawValue: hotkeyPopup.selectItem(at: 1)
        case CGEventFlags.maskCommand.rawValue: hotkeyPopup.selectItem(at: 2)
        default: hotkeyPopup.selectItem(at: 0)
        }

        switch config.spaceBackendMode {
        case .auto: backendPopup.selectItem(at: 0)
        case .modernMacOS27: backendPopup.selectItem(at: 1)
        case .legacyDockSwipe: backendPopup.selectItem(at: 2)
        case .standardFallback: backendPopup.selectItem(at: 3)
        }

        switch config.spaceScope {
        case .allSpaces: scopePopup.selectItem(at: 0)
        case .currentSpace: scopePopup.selectItem(at: 1)
        case .activeDisplay: scopePopup.selectItem(at: 2)
        }

        switch config.displayMode {
        case .iconsAndTitles: displayModePopup.selectItem(at: 0)
        case .thumbnails: displayModePopup.selectItem(at: 1)
        }

        switch config.screenTarget {
        case .activeScreen: screenTargetPopup.selectItem(at: 0)
        case .cursorScreen: screenTargetPopup.selectItem(at: 1)
        case .mainMenuBarScreen: screenTargetPopup.selectItem(at: 2)
        }

        delaySlider.integerValue = config.apparitionDelayMs
        delayValueLabel.stringValue = "\(config.apparitionDelayMs) ms"

        instantJumpCheckbox.state = config.enableInstantSpaceJump ? .on : .off
        badgesCheckbox.state = config.showSpaceBadges ? .on : .off
        minimizedCheckbox.state = config.includeMinimizedWindows ? .on : .off
        hiddenCheckbox.state = config.includeHiddenApps ? .on : .off
    }

    @objc private func delayChanged() {
        let rounded = (delaySlider.integerValue / 10) * 10
        delaySlider.integerValue = rounded
        delayValueLabel.stringValue = "\(rounded) ms"
        settingsChanged()
    }

    @objc private func displayModeChanged() {
        if displayModePopup.indexOfSelectedItem == 1,
           let controller,
           !controller.currentPermissions().screenRecordingGranted {
            controller.requestScreenRecordingPrompt()
        }
        settingsChanged()
    }

    @objc private func settingsChanged() {
        guard let controller else { return }
        var next = controller.config

        switch hotkeyPopup.indexOfSelectedItem {
        case 1: next.hotkey = .controlTab
        case 2: next.hotkey = .commandTab
        default: next.hotkey = .optionTab
        }

        switch backendPopup.indexOfSelectedItem {
        case 1: next.spaceBackendMode = .modernMacOS27
        case 2: next.spaceBackendMode = .legacyDockSwipe
        case 3: next.spaceBackendMode = .standardFallback
        default: next.spaceBackendMode = .auto
        }

        switch scopePopup.indexOfSelectedItem {
        case 1: next.spaceScope = .currentSpace
        case 2: next.spaceScope = .activeDisplay
        default: next.spaceScope = .allSpaces
        }

        next.displayMode = displayModePopup.indexOfSelectedItem == 1 ? .thumbnails : .iconsAndTitles

        switch screenTargetPopup.indexOfSelectedItem {
        case 1: next.screenTarget = .cursorScreen
        case 2: next.screenTarget = .mainMenuBarScreen
        default: next.screenTarget = .activeScreen
        }

        next.apparitionDelayMs = delaySlider.integerValue
        next.enableInstantSpaceJump = instantJumpCheckbox.state == .on
        next.showSpaceBadges = badgesCheckbox.state == .on
        next.includeMinimizedWindows = minimizedCheckbox.state == .on
        next.includeHiddenApps = hiddenCheckbox.state == .on

        controller.updateConfig(next)
    }

    @objc private func openAccessibility() {
        controller?.requestAccessibilityPrompt()
        PermissionManager.openAccessibilitySettings()
    }

    @objc private func openScreenRecording() {
        controller?.requestScreenRecordingPrompt()
        PermissionManager.openScreenRecordingSettings()
    }

    @objc private func testLeft() {
        controller?.testSpaceJump(direction: .left)
    }

    @objc private func testRight() {
        controller?.testSpaceJump(direction: .right)
    }

    @objc private func copyDiagnostics() {
        guard let summary = controller?.buildDiagnosticSummary() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(summary, forType: .string)
        diagnosticLabel.stringValue = "Copied diagnostics to clipboard."
    }

    // MARK: - Helpers

    private func sectionHeader(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .bold)
        return label
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.widthAnchor.constraint(equalToConstant: 460).isActive = true
        return box
    }

    private func permissionRow(label: String, status: NSTextField, button: NSButton) -> NSView {
        let title = NSTextField(labelWithString: label)
        title.alignment = .right
        title.widthAnchor.constraint(equalToConstant: 130).isActive = true
        let stack = NSStackView(views: [title, status, button])
        stack.orientation = .horizontal
        stack.spacing = 10
        return stack
    }

    private func labeledRow(_ label: String, control: NSView) -> NSView {
        let title = NSTextField(labelWithString: label)
        title.alignment = .right
        title.widthAnchor.constraint(equalToConstant: 130).isActive = true
        let stack = NSStackView(views: [title, control])
        stack.orientation = .horizontal
        stack.spacing = 10
        return stack
    }
}
