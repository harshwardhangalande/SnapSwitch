import AppKit
import SnapSwitchCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, SwitcherUIDelegate {
    private let controller = SnapSwitchController()
    private lazy var panelController = SwitcherPanelController(controller: controller)
    private lazy var peekPanelController = PeekPanelController(controller: controller)
    private lazy var settingsController = SettingsWindowController(controller: controller)
    private var menuBarController: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        controller.uiDelegate = self
        controller.excludedWindowIDsProvider = { [weak self] in
            var ids: Set<WindowID> = []
            if let wid = self?.panelController.panelWindowID {
                ids.insert(wid)
            }
            if let peekWID = self?.peekPanelController.panelWindowID {
                ids.insert(peekWID)
            }
            return ids
        }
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
        config: SwitcherConfig,
        geometry: SwitcherPanelGeometry,
        screenRecordingGranted: Bool
    ) {
        panelController.show(
            windows: windows,
            displays: displays,
            selectedIndex: selectedIndex,
            config: config,
            geometry: geometry,
            screenRecordingGranted: screenRecordingGranted
        )
    }

    func switcherDidUpdateSelection(selectedIndex: Int) {
        panelController.updateSelection(selectedIndex: selectedIndex)
    }

    func switcherDidUpdateWindows(
        windows: [WindowItem],
        displays: [DisplaySpacesDescriptor],
        selectedIndex: Int,
        geometry: SwitcherPanelGeometry,
        screenRecordingGranted: Bool
    ) {
        panelController.show(
            windows: windows,
            displays: displays,
            selectedIndex: selectedIndex,
            config: controller.config,
            geometry: geometry,
            screenRecordingGranted: screenRecordingGranted
        )
    }

    func switcherDidUpdatePeek(
        window: WindowItem?,
        displays: [DisplaySpacesDescriptor],
        screenRecordingGranted: Bool
    ) {
        guard let window else {
            peekPanelController.hide()
            return
        }
        let perms = controller.currentPermissions()
        peekPanelController.show(
            window: window,
            displays: displays,
            screenTarget: controller.config.screenTarget,
            screenRecordingGranted: screenRecordingGranted,
            screenRecordingNeedsRelaunch: perms.screenRecordingNeedsRelaunch,
            seedImage: panelController.cachedDisplayedThumbnail(for: window.id),
            relativeToSwitcherWindowNumber: panelController.windowNumber
        )
    }

    func switcherDidRequestHide() {
        peekPanelController.hide()
        panelController.hide()
    }

    func permissionsDidUpdate(_ status: PermissionStatus) {
        panelController.updateScreenRecordingRelaunchState(status.screenRecordingNeedsRelaunch)
        menuBarController?.updatePermissions(
            status,
            hotkeyLabel: controller.config.hotkeySummaryLabel,
            displayMode: controller.config.displayMode
        )
        settingsController.updatePermissions(status)
    }

    func diagnosticsDidUpdate(_ message: String) {
        settingsController.setDiagnosticMessage(message)
    }
}
