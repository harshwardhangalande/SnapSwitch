import AppKit
import SnapSwitchCore

@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private weak var controller: SnapSwitchController?
    private let onOpenSettings: () -> Void

    private let statusMenuItem = NSMenuItem(title: "Checking permissions…", action: nil, keyEquivalent: "")
    private let grantAXMenuItem = NSMenuItem(title: "Grant Accessibility Permission…", action: #selector(grantAccessibilityClicked), keyEquivalent: "")

    init(controller: SnapSwitchController, onOpenSettings: @escaping () -> Void) {
        self.controller = controller
        self.onOpenSettings = onOpenSettings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        setupStatusItem()
    }

    func updatePermissions(_ status: PermissionStatus, hotkeyLabel: String) {
        if status.accessibilityGranted {
            statusMenuItem.title = "Ready (\(hotkeyLabel) • Instant Space Jump)"
            grantAXMenuItem.isHidden = true
        } else {
            statusMenuItem.title = "Accessibility Required"
            grantAXMenuItem.isHidden = false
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
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        grantAXMenuItem.target = self
        menu.addItem(grantAXMenuItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsClicked), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let jumpLeftItem = NSMenuItem(title: "Test Space Jump ←", action: #selector(testJumpLeft), keyEquivalent: "")
        jumpLeftItem.target = self
        menu.addItem(jumpLeftItem)

        let jumpRightItem = NSMenuItem(title: "Test Space Jump →", action: #selector(testJumpRight), keyEquivalent: "")
        jumpRightItem.target = self
        menu.addItem(jumpRightItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit SnapSwitch", action: #selector(quitClicked), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func grantAccessibilityClicked() {
        controller?.requestAccessibilityPrompt()
        PermissionManager.openAccessibilitySettings()
    }

    @objc private func openSettingsClicked() {
        onOpenSettings()
    }

    @objc private func testJumpLeft() {
        controller?.testSpaceJump(direction: .left)
    }

    @objc private func testJumpRight() {
        controller?.testSpaceJump(direction: .right)
    }

    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }
}
