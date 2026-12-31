import AppKit
import SnapSwitchCore

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class SwitcherPanelController {
    private let panel: NSPanel
    private let effectView = NSVisualEffectView()
    private let scrollView = NSScrollView()
    private let documentView = FlippedDocumentView()
    private let footerLabel = NSTextField(labelWithString: "")

    private weak var controller: SnapSwitchController?
    private var rowViews: [SwitcherRowView] = []
    private var cardViews: [SwitcherThumbnailCardView] = []
    private var iconCache: [String: NSImage] = [:]
    private struct DisplayedThumbnail {
        let owner: pid_t
        let bounds: CGSize
        let image: CGImage
    }
    private var lastDisplayedThumbnails: [WindowID: DisplayedThumbnail] = [:]
    private var thumbnailLoadTask: Task<Void, Never>?
    private var screenRecordingNeedsRelaunch = false
    private var currentSelectedIndex: Int = 0

    func updateScreenRecordingRelaunchState(_ needsRelaunch: Bool) {
        screenRecordingNeedsRelaunch = needsRelaunch
    }

    var panelWindowID: WindowID? {
        WindowEnumerator.validWindowID(fromWindowNumber: panel.windowNumber)
    }

    var windowNumber: Int {
        panel.windowNumber
    }

    func selectedCardScreenFrame() -> NSRect? {
        let targetView: NSView?
        if currentSelectedIndex >= 0 && currentSelectedIndex < cardViews.count {
            targetView = cardViews[currentSelectedIndex]
        } else if currentSelectedIndex >= 0 && currentSelectedIndex < rowViews.count {
            targetView = rowViews[currentSelectedIndex]
        } else {
            targetView = nil
        }
        guard let view = targetView else { return nil }
        let inWindow = view.convert(view.bounds, to: nil)
        return panel.convertToScreen(inWindow)
    }

    func cachedDisplayedThumbnail(for item: WindowItem) -> CGImage? {
        guard let cached = lastDisplayedThumbnails[item.id],
              cached.owner == item.pid, cached.bounds == item.bounds.size else { return nil }
        return cached.image
    }

    init(controller: SnapSwitchController) {
        self.controller = controller
        self.panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 190),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        configurePanel()
    }

    func show(
        windows: [WindowItem],
        displays: [DisplaySpacesDescriptor],
        selectedIndex: Int,
        config: SwitcherConfig,
        geometry: SwitcherPanelGeometry,
        screenRecordingGranted: Bool
    ) {
        thumbnailLoadTask?.cancel()
        if controller?.isPrivacyBlurActive == true || !screenRecordingGranted {
            lastDisplayedThumbnails.removeAll()
        }
        currentSelectedIndex = selectedIndex
        rebuildContents(
            windows: windows,
            displays: displays,
            selectedIndex: selectedIndex,
            config: config,
            geometry: geometry,
            screenRecordingGranted: screenRecordingGranted
        )
        positionPanel(screenTarget: config.screenTarget)
        panel.orderFrontRegardless()
        scrollSelectionIntoView(index: selectedIndex)

        if config.displayMode == .thumbnails && screenRecordingGranted && !screenRecordingNeedsRelaunch && !windows.isEmpty {
            loadThumbnailsAsync(windows: windows)
        }
    }

    func updateSelection(selectedIndex: Int) {
        currentSelectedIndex = selectedIndex
        for (idx, view) in rowViews.enumerated() {
            view.isSelected = (idx == selectedIndex)
        }
        for (idx, view) in cardViews.enumerated() {
            view.isSelected = (idx == selectedIndex)
        }
        scrollSelectionIntoView(index: selectedIndex)
    }

    func hide() {
        thumbnailLoadTask?.cancel()
        thumbnailLoadTask = nil
        panel.orderOut(nil)
        // Hidden panels need no second image cache or retained thumbnail views.
        lastDisplayedThumbnails.removeAll()
        documentView.subviews.forEach { $0.removeFromSuperview() }
        cardViews.removeAll()
        rowViews.removeAll()
        if iconCache.count > 64 { iconCache.removeAll() }
    }

    // MARK: - Setup & Layout

    private func configurePanel() {
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true

        effectView.translatesAutoresizingMaskIntoConstraints = true
        effectView.autoresizingMask = [.width, .height]
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 22
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        effectView.layer?.masksToBounds = true

        scrollView.translatesAutoresizingMaskIntoConstraints = true
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = documentView

        footerLabel.translatesAutoresizingMaskIntoConstraints = true
        footerLabel.font = .systemFont(ofSize: 11, weight: .medium)
        footerLabel.textColor = .secondaryLabelColor
        footerLabel.alignment = .center
        footerLabel.lineBreakMode = .byTruncatingTail
        footerLabel.isHidden = true

        effectView.addSubview(scrollView)
        effectView.addSubview(footerLabel)
        panel.contentView = effectView
    }

    private func rebuildContents(
        windows: [WindowItem],
        displays: [DisplaySpacesDescriptor],
        selectedIndex: Int,
        config: SwitcherConfig,
        geometry: SwitcherPanelGeometry,
        screenRecordingGranted: Bool
    ) {
        for subview in documentView.subviews {
            subview.removeFromSuperview()
        }
        rowViews.removeAll()
        cardViews.removeAll()

        panel.setContentSize(geometry.panelSize)
        effectView.frame = NSRect(origin: .zero, size: geometry.panelSize)
        scrollView.frame = geometry.scrollFrame
        documentView.frame = NSRect(origin: .zero, size: geometry.documentSize)

        if let footerFrame = geometry.footerFrame {
            footerLabel.stringValue = screenRecordingNeedsRelaunch
                ? "Screen Recording enabled — click Settings → Relaunch SnapSwitch to activate live previews"
                : "Enable Screen Recording in SnapSwitch → Settings for live window previews"
            if let query = controller?.searchQuery {
                let text = query.isEmpty ? "Search windows" : query
                footerLabel.stringValue = "⌕  \(text)    ·    \(windows.count) matches    ·    Esc to clear"
            }
            footerLabel.frame = footerFrame
            footerLabel.isHidden = false
        } else {
            footerLabel.isHidden = true
        }

        if windows.isEmpty {
            let emptyLabel = NSTextField(labelWithString: controller?.searchQuery == nil ? "No open windows here. Press a pinned number to launch its app." : "No matching windows")
            emptyLabel.font = .systemFont(ofSize: 13, weight: .medium)
            emptyLabel.textColor = .secondaryLabelColor
            emptyLabel.alignment = .center
            emptyLabel.frame = NSRect(
                x: 0,
                y: max(0, (geometry.documentSize.height - 20) / 2.0),
                width: geometry.documentSize.width,
                height: 20
            )
            documentView.addSubview(emptyLabel)
            return
        }

        switch config.displayMode {
        case .iconsAndTitles:
            for (index, item) in windows.enumerated() {
                let rowFrame = geometry.itemFrames[index]
                let row = SwitcherRowView(
                    frame: rowFrame,
                    rowIndex: index,
                    shortcut: controller?.shortcutNumber(item),
                    pinned: controller?.pinned(item) == true,
                    item: controller?.displayedItem(item) ?? item,
                    icon: iconForApp(item: item),
                    badgeText: item.spaceBadge(in: displays),
                    showBadge: config.showSpaceBadges
                )
                row.isSelected = (index == selectedIndex)
                row.onHover = { [weak controller] idx in
                    controller?.handleHoveredRow(index: idx)
                }
                row.onClick = { [weak controller] idx in
                    controller?.handleClickedRow(index: idx)
                }
                documentView.addSubview(row)
                rowViews.append(row)
            }

        case .thumbnails:
            let activeIDs = Set(windows.map(\.id))
            lastDisplayedThumbnails = lastDisplayedThumbnails.filter { activeIDs.contains($0.key) }
            for (index, item) in windows.enumerated() {
                let cardFrame = geometry.itemFrames[index]
                let card = SwitcherThumbnailCardView(
                    frame: cardFrame,
                    rowIndex: index,
                    shortcut: controller?.shortcutNumber(item),
                    pinned: controller?.pinned(item) == true,
                    item: controller?.displayedItem(item) ?? item,
                    icon: iconForApp(item: item),
                    displays: displays,
                    showBadge: config.showSpaceBadges,
                    screenRecordingGranted: screenRecordingGranted
                )
                if controller?.captureAllowed(item) == false {
                    lastDisplayedThumbnails[item.id] = nil
                } else if controller?.shouldBlurThumbnail(for: item) == true {
                    card.setPrivacyBlurred(true)
                } else if screenRecordingGranted, let cached = cachedDisplayedThumbnail(for: item) {
                    card.setPreviewImage(cached)
                }
                card.isSelected = (index == selectedIndex)
                card.onHover = { [weak controller] idx in
                    controller?.handleHoveredRow(index: idx)
                }
                card.onClick = { [weak controller] idx in
                    controller?.handleClickedRow(index: idx)
                }
                documentView.addSubview(card)
                cardViews.append(card)
            }
        }
    }

    private func displayThumbnail(_ image: CGImage, for item: WindowItem, index: Int) {
        guard let controller, controller.captureAllowed(item), cardViews.indices.contains(index) else { return }
        let card = cardViews[index]
        if controller.shouldBlurThumbnail(for: item) {
            lastDisplayedThumbnails[item.id] = nil
            guard let blurred = ImageBlurRenderer.blurredImage(from: image) else {
                card.setPrivacyBlurred(true)
                return
            }
            card.setPreviewImage(blurred, isPrivacyBlurred: true)
        } else {
            lastDisplayedThumbnails[item.id] = DisplayedThumbnail(owner: item.pid, bounds: item.bounds.size, image: image)
            card.setPreviewImage(image)
        }
    }

    private func loadThumbnailsAsync(windows: [WindowItem]) {
        thumbnailLoadTask = Task { @MainActor [weak self, weak controller] in
            guard let self, let controller else { return }

            var pending: [(Int, WindowItem)] = []
            let center = self.currentSelectedIndex
            let prioritized = windows.indices.sorted { abs($0 - center) < abs($1 - center) }
            for index in prioritized {
                let item = windows[index]
                guard !Task.isCancelled else { return }
                guard controller.captureAllowed(item) else { continue }
                if !controller.shouldBlurThumbnail(for: item),
                   let cached = await controller.cachedThumbnailIfReady(for: item) {
                    guard !Task.isCancelled else { return }
                    self.displayThumbnail(cached, for: item, index: index)
                } else {
                    pending.append((index, item))
                }
            }

            guard !pending.isEmpty, !Task.isCancelled else { return }

            // Bound concurrent capture and finish the nearest cards first.
            for start in stride(from: 0, to: pending.count, by: 3) {
                guard !Task.isCancelled else { return }
                await withTaskGroup(of: (Int, WindowItem, CGImage?).self) { group in
                    for (index, item) in pending[start...].prefix(3) {
                        group.addTask {
                            let img = await controller.thumbnail(for: item)
                            return (index, item, img)
                        }
                    }
                    for await (index, item, image) in group {
                        guard !Task.isCancelled else { break }
                        if let image { self.displayThumbnail(image, for: item, index: index) }
                    }
                }
            }
        }
    }

    private func scrollSelectionIntoView(index: Int) {
        if index >= 0 && index < rowViews.count {
            rowViews[index].scrollToVisible(rowViews[index].bounds)
        } else if index >= 0 && index < cardViews.count {
            cardViews[index].scrollToVisible(cardViews[index].bounds)
        }
    }

    private func positionPanel(screenTarget: SwitcherScreenTarget) {
        let targetScreen = resolveScreen(target: screenTarget) ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen = targetScreen else { return }
        let frame = screen.visibleFrame
        let size = panel.frame.size
        let origin = NSPoint(
            x: frame.midX - size.width / 2.0,
            y: frame.midY - size.height / 2.0
        )
        panel.setFrameOrigin(origin)
    }

    private func resolveScreen(target: SwitcherScreenTarget) -> NSScreen? {
        switch target {
        case .mainMenuBarScreen:
            return NSScreen.screens.first
        case .cursorScreen:
            let mouse = NSEvent.mouseLocation
            return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        case .activeScreen:
            let mouse = NSEvent.mouseLocation
            return NSScreen.main
                ?? NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
                ?? NSScreen.screens.first
        }
    }

    private func iconForApp(item: WindowItem) -> NSImage {
        let key = item.bundleIdentifier ?? "pid-\(item.pid)"
        if let cached = iconCache[key] {
            return cached
        }
        let runningApp = item.pid > 0 ? NSRunningApplication(processIdentifier: item.pid) : nil
        if item.isApplicationOnly, let icon = runningApp?.icon, icon.isValid {
            iconCache[key] = icon
            return icon
        }
        if let bundleURL = runningApp?.bundleURL {
            let icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
            if !icon.representations.isEmpty {
                iconCache[key] = icon
                return icon
            }
        }
        if let bundleID = item.bundleIdentifier,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            if !icon.representations.isEmpty {
                iconCache[key] = icon
                return icon
            }
        }
        if let icon = runningApp?.icon, !icon.representations.isEmpty {
            iconCache[key] = icon
            return icon
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }
}
