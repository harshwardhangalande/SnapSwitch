import AppKit
import SnapSwitchCore

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private weak var controller: SnapSwitchController?
    var onOptions: (() -> Void)?
    private let onOpenSettings: () -> Void

    private let statusMenuItem = NSMenuItem(title: "Checking permissions…", action: nil, keyEquivalent: "")
    private let grantAXMenuItem = NSMenuItem(title: "Grant Accessibility Permission…", action: #selector(grantAccessibilityClicked), keyEquivalent: "")
    private let grantSRMenuItem = NSMenuItem(title: "Grant Screen Recording for Previews…", action: #selector(grantScreenRecordingClicked), keyEquivalent: "")
    private let relaunchSRMenuItem = NSMenuItem(title: "Relaunch SnapSwitch to Activate Previews", action: #selector(relaunchForSRClicked), keyEquivalent: "")
    private let privacyBlurMenuItem = NSMenuItem(title: "Privacy Blur (Meeting Mode)", action: #selector(togglePrivacyBlurClicked), keyEquivalent: "")
    private let autoPrivacyBlurMenuItem = NSMenuItem(title: "Auto-Blur When Screen Sharing", action: #selector(toggleAutoPrivacyBlurClicked), keyEquivalent: "")
    private let startAtLoginMenuItem = NSMenuItem(title: "Start at Login", action: #selector(toggleStartAtLoginClicked), keyEquivalent: "")

    init(controller: SnapSwitchController, onOpenSettings: @escaping () -> Void) {
        self.controller = controller
        self.onOpenSettings = onOpenSettings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        setupStatusItem()
    }

    func updatePermissions(
        _ status: PermissionStatus,
        hotkeyLabel: String,
        displayMode: SwitcherDisplayMode,
        privacyBlurEnabled: Bool = false,
        privacyBlurAutoDetect: Bool = true,
        privacyBlurActive: Bool = false,
        screenSharingDetected: Bool = false
    ) {
        if status.accessibilityGranted {
            if privacyBlurActive {
                statusMenuItem.title = screenSharingDetected && !privacyBlurEnabled
                    ? "Ready (\(hotkeyLabel) • Privacy Blur: Screen Share)"
                    : "Ready (\(hotkeyLabel) • Privacy Blur On)"
            } else {
                statusMenuItem.title = "Ready (\(hotkeyLabel) • Instant Space Jump)"
            }
            grantAXMenuItem.isHidden = true
        } else {
            statusMenuItem.title = "Accessibility Required"
            grantAXMenuItem.isHidden = false
        }

        let needsSR = (displayMode == .thumbnails && !status.screenRecordingGranted)
        grantSRMenuItem.isHidden = !needsSR
        let needsRelaunch = (displayMode == .thumbnails && status.screenRecordingNeedsRelaunch)
        relaunchSRMenuItem.isHidden = !needsRelaunch

        privacyBlurMenuItem.state = privacyBlurEnabled ? .on : .off
        privacyBlurMenuItem.title = (screenSharingDetected && !privacyBlurEnabled && privacyBlurAutoDetect)
            ? "Privacy Blur (Auto-Active — Screen Sharing)"
            : "Privacy Blur (Meeting Mode)"
        autoPrivacyBlurMenuItem.state = privacyBlurAutoDetect ? .on : .off
        updateStatusIcon(privacyBlurActive: privacyBlurActive)
    }

    private func updateStatusIcon(privacyBlurActive: Bool) {
        guard let button = statusItem.button else { return }
        let symbolName = privacyBlurActive ? "lock.rectangle.stack" : "rectangle.stack"
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "SnapSwitch")
            ?? NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: "SnapSwitch") {
            image.isTemplate = true
            button.image = image
        } else {
            button.title = "SS"
        }
    }

    private func setupStatusItem() {
        if let button = statusItem.button {
            if let image = NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: "SnapSwitch") {
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "SS"
            }
        }

        let menu = NSMenu()
        menu.delegate = self
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        grantAXMenuItem.target = self
        menu.addItem(grantAXMenuItem)

        grantSRMenuItem.target = self
        grantSRMenuItem.isHidden = true
        menu.addItem(grantSRMenuItem)

        relaunchSRMenuItem.target = self
        relaunchSRMenuItem.isHidden = true
        menu.addItem(relaunchSRMenuItem)

        menu.addItem(.separator())

        privacyBlurMenuItem.target = self
        menu.addItem(privacyBlurMenuItem)

        autoPrivacyBlurMenuItem.target = self
        menu.addItem(autoPrivacyBlurMenuItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsClicked), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        let optionsItem = NSMenuItem(title: "Switching Options…", action: #selector(optionsClicked), keyEquivalent: "")
        optionsItem.target = self
        menu.addItem(optionsItem)

        startAtLoginMenuItem.target = self
        startAtLoginMenuItem.state = LaunchAtLoginManager.currentState().isChecked ? .on : .off
        menu.addItem(startAtLoginMenuItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit SnapSwitch", action: #selector(quitClicked), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func grantAccessibilityClicked() {
        if let controller, !controller.currentPermissions().accessibilityGranted {
            controller.requestAccessibilityPrompt()
        }
        PermissionManager.openAccessibilitySettings()
    }

    @objc private func grantScreenRecordingClicked() {
        PermissionManager.openScreenRecordingSettings()
    }

    @objc private func relaunchForSRClicked() {
        controller?.relaunchApplication()
    }

    func menuWillOpen(_ menu: NSMenu) {
        startAtLoginMenuItem.state = LaunchAtLoginManager.currentState().isChecked ? .on : .off
        if let controller {
            privacyBlurMenuItem.state = controller.config.privacyBlur.enabled ? .on : .off
            autoPrivacyBlurMenuItem.state = controller.config.privacyBlur.autoDetectScreenSharing ? .on : .off
        }
    }

    @objc private func togglePrivacyBlurClicked() {
        guard let controller else { return }
        controller.setPrivacyBlurEnabled(!controller.config.privacyBlur.enabled)
    }

    @objc private func toggleAutoPrivacyBlurClicked() {
        guard let controller else { return }
        controller.setPrivacyBlurAutoDetect(!controller.config.privacyBlur.autoDetectScreenSharing)
    }

    @objc private func toggleStartAtLoginClicked() {
        let shouldEnable = !LaunchAtLoginManager.currentState().isChecked
        let result = LaunchAtLoginManager.setEnabled(shouldEnable)
        switch result {
        case let .success(state):
            startAtLoginMenuItem.state = state.isChecked ? .on : .off
            if state == .requiresApproval {
                LaunchAtLoginManager.openLoginItemsSettings()
            }
        case let .failure(error):
            startAtLoginMenuItem.state = LaunchAtLoginManager.currentState().isChecked ? .on : .off
            controller?.uiDelegate?.diagnosticsDidUpdate("Start at Login error: \(error.localizedDescription)")
        }
    }

    @objc private func optionsClicked() { onOptions?() }

    @objc private func openSettingsClicked() {
        onOpenSettings()
    }

    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }
}
