import AppKit
import SnapSwitchCore

@MainActor
final class SettingsWindowController: NSWindowController, NSTextFieldDelegate {
    private weak var controller: SnapSwitchController?
    var onAppIconStyleChanged: (() -> Void)?

    private var switchingOptions: SwitchingOptionsWindow?
    private let axStatusLabel = NSTextField(labelWithString: "")
    private let axButton = NSButton(title: "Open Settings", target: nil, action: nil)
    private let srStatusLabel = NSTextField(labelWithString: "")
    private let srButton = NSButton(title: "Open Settings", target: nil, action: nil)

    private let hotkeyPopup = NSPopUpButton()
    private let overrideCommandTabCheckbox = NSButton(checkboxWithTitle: "Override macOS ⌘Tab Switcher", target: nil, action: nil)
    private let backendPopup = NSPopUpButton()
    private let scopePopup = NSPopUpButton()
    private let displayModePopup = NSPopUpButton()
    private let screenTargetPopup = NSPopUpButton()
    private let iconStylePopup = NSPopUpButton()

    private let delaySlider = NSSlider(value: 0, minValue: 0, maxValue: 200, target: nil, action: nil)
    private let delayValueLabel = NSTextField(labelWithString: "0 ms")

    private let instantJumpCheckbox = NSButton(checkboxWithTitle: "Instant Space Jump (No Slide Animation)", target: nil, action: nil)
    private let badgesCheckbox = NSButton(checkboxWithTitle: "Show Space Badges", target: nil, action: nil)
    private let minimizedCheckbox = NSButton(checkboxWithTitle: "Include Minimized Windows", target: nil, action: nil)
    private let hiddenCheckbox = NSButton(checkboxWithTitle: "Include Hidden Apps", target: nil, action: nil)
    private let startAtLoginCheckbox = NSButton(checkboxWithTitle: "Start SnapSwitch at Login", target: nil, action: nil)
    private let privacyBlurCheckbox = NSButton(checkboxWithTitle: "Enable Privacy Blur (Meeting Mode)", target: nil, action: nil)
    private let privacyAutoDetectCheckbox = NSButton(checkboxWithTitle: "Auto-Blur When Screen Sharing Is Detected", target: nil, action: nil)
    private let privacyStatusLabel = NSTextField(labelWithString: "Off")
    private let privacyMessagesCheckbox = NSButton(checkboxWithTitle: "Messages", target: nil, action: nil)
    private let privacyMailCheckbox = NSButton(checkboxWithTitle: "Mail", target: nil, action: nil)
    private let privacyPasswordsCheckbox = NSButton(checkboxWithTitle: "1Password", target: nil, action: nil)
    private let privacyWhatsAppCheckbox = NSButton(checkboxWithTitle: "WhatsApp", target: nil, action: nil)
    private let privacyBankingCheckbox = NSButton(checkboxWithTitle: "Banking", target: nil, action: nil)
    private let privacyCustomRulesField = NSTextField(string: "")
    private let diagnosticLabel = NSTextField(labelWithString: "SnapSwitch v\(SnapSwitchCoreInfo.buildLabel)")

    init(controller: SnapSwitchController) {
        self.controller = controller
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 760),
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

    @objc func showSwitchingOptions() {
        guard let controller else { return }
        if switchingOptions == nil { switchingOptions = SwitchingOptionsWindow(controller: controller) }
        switchingOptions?.show()
    }

    func showWindowAndFocus() {
        syncFromConfig()
        if let controller {
            updatePermissions(controller.currentPermissions())
        }
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        controller?.refreshWindowsNow()
    }

    func updatePermissions(_ status: PermissionStatus) {
        axStatusLabel.stringValue = status.accessibilityGranted ? "Granted" : "Required — Not Granted"
        axStatusLabel.textColor = status.accessibilityGranted ? .systemGreen : .systemOrange
        axButton.isHidden = status.accessibilityGranted

        if status.screenRecordingNeedsRelaunch {
            srStatusLabel.stringValue = "Granted — Relaunch Required to Activate"
            srStatusLabel.textColor = .systemOrange
            srButton.title = "Relaunch Now"
            srButton.action = #selector(relaunchApp)
            srButton.isHidden = false
        } else {
            srStatusLabel.stringValue = status.screenRecordingGranted ? "Granted" : "Optional (only for Thumbnails)"
            srStatusLabel.textColor = status.screenRecordingGranted ? .systemGreen : .secondaryLabelColor
            srButton.title = "Open Settings"
            srButton.action = #selector(openScreenRecording)
            srButton.isHidden = false
        }
    }

    func updatePrivacyBlurStatus(manualEnabled: Bool, autoDetect: Bool, screenSharingDetected: Bool) {
        if manualEnabled {
            privacyStatusLabel.stringValue = screenSharingDetected
                ? "Active — Manual (Screen Sharing Detected)"
                : "Active — Manual"
            privacyStatusLabel.textColor = .systemGreen
        } else if autoDetect && screenSharingDetected {
            privacyStatusLabel.stringValue = "Active — Screen Sharing Detected"
            privacyStatusLabel.textColor = .systemGreen
        } else if autoDetect {
            privacyStatusLabel.stringValue = "Standby (Watching for Screen Share)"
            privacyStatusLabel.textColor = .secondaryLabelColor
        } else {
            privacyStatusLabel.stringValue = "Off"
            privacyStatusLabel.textColor = .secondaryLabelColor
        }
        privacyBlurCheckbox.state = manualEnabled ? .on : .off
        privacyAutoDetectCheckbox.state = autoDetect ? .on : .off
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

        hotkeyPopup.addItems(withTitles: ["⌥Tab (Windows-style)", "⌃Tab", "⌘Tab (Replace macOS Switcher)"])
        hotkeyPopup.target = self
        hotkeyPopup.action = #selector(settingsChanged)
        root.addArrangedSubview(labeledRow("Hotkey:", control: hotkeyPopup))

        overrideCommandTabCheckbox.target = self
        overrideCommandTabCheckbox.action = #selector(settingsChanged)
        root.addArrangedSubview(overrideCommandTabCheckbox)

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
        delaySlider.toolTip = "Quick taps released faster than this switch to the previous window without showing the overlay"
        root.addArrangedSubview(labeledRow("Quick-Tap Delay:", control: delayStack))

        root.addArrangedSubview(separator())

        // Appearance
        root.addArrangedSubview(sectionHeader("Appearance"))

        displayModePopup.addItems(withTitles: ["Window Previews + Icons (AltTab Style)", "Icons + Titles Only (No Screen Recording)"])
        displayModePopup.target = self
        displayModePopup.action = #selector(displayModeChanged)
        root.addArrangedSubview(labeledRow("Display Style:", control: displayModePopup))

        screenTargetPopup.addItems(withTitles: ["Active Screen", "Screen with Mouse Cursor", "Main Menu Bar Screen"])
        screenTargetPopup.target = self
        screenTargetPopup.action = #selector(settingsChanged)
        root.addArrangedSubview(labeledRow("Show Switcher On:", control: screenTargetPopup))

        iconStylePopup.addItems(withTitles: ["Auto (Match macOS)", "Dark (Machined Silver)", "Light (Machined Silver)"])
        iconStylePopup.target = self
        iconStylePopup.action = #selector(settingsChanged)
        root.addArrangedSubview(labeledRow("App Icon:", control: iconStylePopup))

        for box in [badgesCheckbox, minimizedCheckbox, hiddenCheckbox] {
            box.target = self
            box.action = #selector(settingsChanged)
            root.addArrangedSubview(box)
        }

        startAtLoginCheckbox.target = self
        startAtLoginCheckbox.action = #selector(startAtLoginChanged)
        root.addArrangedSubview(startAtLoginCheckbox)

        root.addArrangedSubview(separator())

        // Privacy Blur
        let privacyHeaderRow = NSStackView(views: [sectionHeader("Privacy Blur"), privacyStatusLabel])
        privacyHeaderRow.orientation = .horizontal
        privacyHeaderRow.alignment = .firstBaseline
        privacyHeaderRow.spacing = 10
        privacyStatusLabel.font = .systemFont(ofSize: 11, weight: .medium)
        privacyStatusLabel.textColor = .secondaryLabelColor
        root.addArrangedSubview(privacyHeaderRow)

        for box in [privacyBlurCheckbox, privacyAutoDetectCheckbox] {
            box.target = self
            box.action = #selector(settingsChanged)
            root.addArrangedSubview(box)
        }

        let presetCheckboxes: [NSButton] = [
            privacyMessagesCheckbox,
            privacyMailCheckbox,
            privacyPasswordsCheckbox,
            privacyWhatsAppCheckbox,
            privacyBankingCheckbox
        ]
        for box in presetCheckboxes {
            box.target = self
            box.action = #selector(settingsChanged)
        }
        let presetRow1 = NSStackView(views: [privacyMessagesCheckbox, privacyMailCheckbox, privacyPasswordsCheckbox])
        presetRow1.orientation = .horizontal
        presetRow1.spacing = 16
        let presetRow2 = NSStackView(views: [privacyWhatsAppCheckbox, privacyBankingCheckbox])
        presetRow2.orientation = .horizontal
        presetRow2.spacing = 16
        root.addArrangedSubview(labeledRow("Blur Apps:", control: presetRow1))
        root.addArrangedSubview(labeledRow("", control: presetRow2))

        privacyCustomRulesField.placeholderString = "e.g. Slack, Notion, Chase, com.linear"
        privacyCustomRulesField.delegate = self
        privacyCustomRulesField.target = self
        privacyCustomRulesField.action = #selector(settingsChanged)
        privacyCustomRulesField.widthAnchor.constraint(equalToConstant: 318).isActive = true
        root.addArrangedSubview(labeledRow("Custom Rules:", control: privacyCustomRulesField))

        root.addArrangedSubview(separator())

        // Footer
        let copyBtn = NSButton(title: "Copy Diagnostics", target: self, action: #selector(copyDiagnostics))
        diagnosticLabel.font = .systemFont(ofSize: 11)
        diagnosticLabel.textColor = .secondaryLabelColor
        diagnosticLabel.lineBreakMode = .byTruncatingMiddle
        diagnosticLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let optionsButton = NSButton(title: "Switching Options…", target: self, action: #selector(showSwitchingOptions))
        let footerRow = NSStackView(views: [diagnosticLabel, spacer, optionsButton, copyBtn])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 12
        footerRow.widthAnchor.constraint(equalToConstant: 460).isActive = true
        root.addArrangedSubview(footerRow)
    }

    private func syncFromConfig() {
        guard let config = controller?.config else { return }

        switch config.hotkey.modifierFlagsRawValue {
        case CGEventFlags.maskControl.rawValue: hotkeyPopup.selectItem(at: 1)
        case CGEventFlags.maskCommand.rawValue: hotkeyPopup.selectItem(at: 2)
        default: hotkeyPopup.selectItem(at: 0)
        }

        let isCommandPrimary = config.hotkey.modifierFlagsRawValue == CGEventFlags.maskCommand.rawValue
        overrideCommandTabCheckbox.state = (isCommandPrimary || config.overrideCommandTab) ? .on : .off
        overrideCommandTabCheckbox.isEnabled = !isCommandPrimary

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
        case .thumbnails: displayModePopup.selectItem(at: 0)
        case .iconsAndTitles: displayModePopup.selectItem(at: 1)
        }

        switch config.screenTarget {
        case .activeScreen: screenTargetPopup.selectItem(at: 0)
        case .cursorScreen: screenTargetPopup.selectItem(at: 1)
        case .mainMenuBarScreen: screenTargetPopup.selectItem(at: 2)
        }

        switch config.appIconStyle {
        case .auto: iconStylePopup.selectItem(at: 0)
        case .dark: iconStylePopup.selectItem(at: 1)
        case .light: iconStylePopup.selectItem(at: 2)
        }

        startAtLoginCheckbox.state = LaunchAtLoginManager.currentState().isChecked ? .on : .off

        let pb = config.privacyBlur
        privacyBlurCheckbox.state = pb.enabled ? .on : .off
        privacyAutoDetectCheckbox.state = pb.autoDetectScreenSharing ? .on : .off
        privacyMessagesCheckbox.state = pb.enabledCategories.contains(.messages) ? .on : .off
        privacyMailCheckbox.state = pb.enabledCategories.contains(.mail) ? .on : .off
        privacyPasswordsCheckbox.state = pb.enabledCategories.contains(.passwords) ? .on : .off
        privacyWhatsAppCheckbox.state = pb.enabledCategories.contains(.whatsapp) ? .on : .off
        privacyBankingCheckbox.state = pb.enabledCategories.contains(.banking) ? .on : .off
        privacyCustomRulesField.stringValue = pb.customRules.joined(separator: ", ")
        if let controller {
            updatePrivacyBlurStatus(
                manualEnabled: pb.enabled,
                autoDetect: pb.autoDetectScreenSharing,
                screenSharingDetected: controller.isScreenSharingDetected
            )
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
        settingsChanged()
    }

    @objc private func startAtLoginChanged() {
        let shouldEnable = startAtLoginCheckbox.state == .on
        switch LaunchAtLoginManager.setEnabled(shouldEnable) {
        case let .success(state):
            startAtLoginCheckbox.state = state.isChecked ? .on : .off
            switch state {
            case .enabled:
                diagnosticLabel.stringValue = "SnapSwitch will launch automatically at login."
            case .requiresApproval:
                diagnosticLabel.stringValue = "Approve SnapSwitch in System Settings → General → Login Items."
                LaunchAtLoginManager.openLoginItemsSettings()
            case .disabled:
                diagnosticLabel.stringValue = "Start at Login disabled."
            }
        case let .failure(error):
            startAtLoginCheckbox.state = LaunchAtLoginManager.currentState().isChecked ? .on : .off
            diagnosticLabel.stringValue = "Start at Login failed: \(error.localizedDescription)"
        }
    }

    @objc private func settingsChanged() {
        guard let controller else { return }
        var next = controller.config

        switch hotkeyPopup.indexOfSelectedItem {
        case 1: next.hotkey = .controlTab
        case 2: next.hotkey = .commandTab
        default: next.hotkey = .optionTab
        }

        let isCommandPrimary = next.hotkey.modifierFlagsRawValue == CGEventFlags.maskCommand.rawValue
        if isCommandPrimary {
            next.overrideCommandTab = true
            overrideCommandTabCheckbox.state = .on
            overrideCommandTabCheckbox.isEnabled = false
        } else {
            overrideCommandTabCheckbox.isEnabled = true
            next.overrideCommandTab = overrideCommandTabCheckbox.state == .on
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

        next.displayMode = displayModePopup.indexOfSelectedItem == 0 ? .thumbnails : .iconsAndTitles

        switch screenTargetPopup.indexOfSelectedItem {
        case 1: next.screenTarget = .cursorScreen
        case 2: next.screenTarget = .mainMenuBarScreen
        default: next.screenTarget = .activeScreen
        }

        let previousIconStyle = controller.config.appIconStyle
        switch iconStylePopup.indexOfSelectedItem {
        case 1: next.appIconStyle = .dark
        case 2: next.appIconStyle = .light
        default: next.appIconStyle = .auto
        }

        next.apparitionDelayMs = delaySlider.integerValue
        next.enableInstantSpaceJump = instantJumpCheckbox.state == .on
        next.showSpaceBadges = badgesCheckbox.state == .on
        next.includeMinimizedWindows = minimizedCheckbox.state == .on
        next.includeHiddenApps = hiddenCheckbox.state == .on

        var categories: Set<PrivacyBlurCategory> = []
        if privacyMessagesCheckbox.state == .on { categories.insert(.messages) }
        if privacyMailCheckbox.state == .on { categories.insert(.mail) }
        if privacyPasswordsCheckbox.state == .on { categories.insert(.passwords) }
        if privacyWhatsAppCheckbox.state == .on { categories.insert(.whatsapp) }
        if privacyBankingCheckbox.state == .on { categories.insert(.banking) }
        next.privacyBlur = PrivacyBlurConfig(
            enabled: privacyBlurCheckbox.state == .on,
            autoDetectScreenSharing: privacyAutoDetectCheckbox.state == .on,
            enabledCategories: categories,
            customRules: PrivacyBlurConfig.parseCustomRules(from: privacyCustomRulesField.stringValue)
        )

        controller.updateConfig(next)
        guard controller.config == next else { syncFromConfig(); return }
        if next.appIconStyle != previousIconStyle {
            onAppIconStyleChanged?()
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if obj.object as? NSTextField === privacyCustomRulesField {
            settingsChanged()
        }
    }

    @objc private func openAccessibility() {
        if let controller, !controller.currentPermissions().accessibilityGranted {
            controller.requestAccessibilityPrompt()
        }
        PermissionManager.openAccessibilitySettings()
    }

    @objc private func openScreenRecording() {
        PermissionManager.openScreenRecordingSettings()
    }

    @objc private func relaunchApp() {
        controller?.relaunchApplication()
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
