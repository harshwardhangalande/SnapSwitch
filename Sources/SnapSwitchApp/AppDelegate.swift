import AppKit
import SnapSwitchCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, SwitcherUIDelegate {
    private let controller = SnapSwitchController()
    private lazy var panelController = SwitcherPanelController(controller: controller)
    private lazy var peekPanelController = PeekPanelController(controller: controller)
    private lazy var settingsController = SettingsWindowController(controller: controller)
    private var menuBarController: MenuBarController?
    private var appearanceObservation: NSKeyValueObservation?
    private lazy var lightAppIcon: NSImage? = loadBundledIcon(named: "AppIcon")
    private lazy var darkAppIcon: NSImage? = loadBundledIcon(named: "AppIcon-Dark")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        settingsController.onAppIconStyleChanged = { [weak self] in
            self?.applyAppIcon()
        }
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.applyAppIcon()
            }
        }
        applyAppIcon()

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
        menuBarController?.onOptions = { [weak self] in self?.settingsController.showSwitchingOptions() }
        let needsSetup = controller.needsInitialAccessibilitySetup
        controller.start()
        if needsSetup { settingsController.showWindowAndFocus() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        controller.stop()
    }

    private func loadBundledIcon(named name: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "icns") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }

    func applyAppIcon() {
        let useDark: Bool
        switch controller.config.appIconStyle {
        case .dark:
            useDark = true
        case .light:
            useDark = false
        case .auto:
            let match = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            useDark = (match == .darkAqua)
        }
        let targetIcon = useDark ? (darkAppIcon ?? lightAppIcon) : (lightAppIcon ?? darkAppIcon)
        if let targetIcon, NSApp.applicationIconImage !== targetIcon {
            NSApp.applicationIconImage = targetIcon
        }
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
        guard let window, controller.captureAllowed(window) else {
            peekPanelController.hide(animated: true)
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
            isPrivacyBlurred: controller.shouldBlurThumbnail(for: window),
            sourceRectInScreen: panelController.selectedCardScreenFrame(),
            relativeToSwitcherWindowNumber: panelController.windowNumber
        )
    }

    func switcherDidRequestHide() {
        peekPanelController.hide(animated: false)
        panelController.hide()
    }

    func permissionsDidUpdate(_ status: PermissionStatus) {
        panelController.updateScreenRecordingRelaunchState(status.screenRecordingNeedsRelaunch)
        menuBarController?.updatePermissions(
            status,
            hotkeyLabel: controller.config.hotkeySummaryLabel,
            displayMode: controller.config.displayMode,
            privacyBlurEnabled: controller.config.privacyBlur.enabled,
            privacyBlurAutoDetect: controller.config.privacyBlur.autoDetectScreenSharing,
            privacyBlurActive: controller.isPrivacyBlurActive,
            screenSharingDetected: controller.isScreenSharingDetected
        )
        settingsController.updatePermissions(status)
        settingsController.updatePrivacyBlurStatus(
            manualEnabled: controller.config.privacyBlur.enabled,
            autoDetect: controller.config.privacyBlur.autoDetectScreenSharing,
            screenSharingDetected: controller.isScreenSharingDetected
        )
    }

    func diagnosticsDidUpdate(_ message: String) {
        settingsController.setDiagnosticMessage(message)
    }
}
