import AppKit
import SnapSwitchCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, SwitcherUIDelegate {
    private let controller = SnapSwitchController()
    private lazy var panelController = SwitcherPanelController(controller: controller)
    private lazy var settingsController = SettingsWindowController(controller: controller)
    private var menuBarController: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        controller.uiDelegate = self
        menuBarController = MenuBarController(controller: controller) { [weak self] in
            self?.settingsController.showWindowAndFocus()
        }
        controller.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.stop()
    }

    // MARK: - SwitcherUIDelegate

    func switcherDidRequestShow(
        windows: [WindowItem],
        displays: [DisplaySpacesDescriptor],
        selectedIndex: Int,
        config: SwitcherConfig
    ) {
        panelController.show(windows: windows, displays: displays, selectedIndex: selectedIndex, config: config)
    }

    func switcherDidUpdateSelection(selectedIndex: Int) {
        panelController.updateSelection(selectedIndex: selectedIndex)
    }

    func switcherDidUpdateWindows(
        windows: [WindowItem],
        displays: [DisplaySpacesDescriptor],
        selectedIndex: Int
    ) {
        panelController.show(windows: windows, displays: displays, selectedIndex: selectedIndex, config: controller.config)
    }

    func switcherDidRequestHide() {
        panelController.hide()
    }

    func permissionsDidUpdate(_ status: PermissionStatus) {
        menuBarController?.updatePermissions(status, hotkeyLabel: controller.config.hotkey.displayLabel)
        settingsController.updatePermissions(status)
    }

    func diagnosticsDidUpdate(_ message: String) {
        settingsController.setDiagnosticMessage(message)
    }
}
