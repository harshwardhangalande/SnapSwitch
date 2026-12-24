import AppKit
import SnapSwitchCore

@MainActor
final class SwitcherPanelController {
    private let panel: NSPanel
    private let effectView = NSVisualEffectView()
    private let scrollView = NSScrollView()
    private let contentStack = NSStackView()

    private weak var controller: SnapSwitchController?
    private var rowViews: [SwitcherRowView] = []
    private var cardViews: [SwitcherThumbnailCardView] = []
    private var iconCache: [String: NSImage] = [:]
    private var thumbnailLoadTask: Task<Void, Never>?

    init(controller: SnapSwitchController) {
        self.controller = controller
        self.panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 120),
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
        config: SwitcherConfig
    ) {
        thumbnailLoadTask?.cancel()
        rebuildContents(windows: windows, displays: displays, selectedIndex: selectedIndex, config: config)
        positionPanel(screenTarget: config.screenTarget)
        panel.orderFrontRegardless()
        scrollSelectionIntoView(index: selectedIndex)

        if config.displayMode == .thumbnails {
            loadThumbnailsAsync(windows: windows)
        }
    }

    func updateSelection(selectedIndex: Int) {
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

        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 14
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        effectView.layer?.masksToBounds = true

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 4

        let clipDoc = NSView()
        clipDoc.translatesAutoresizingMaskIntoConstraints = false
        clipDoc.addSubview(contentStack)

        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: clipDoc.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: clipDoc.trailingAnchor),
            contentStack.topAnchor.constraint(equalTo: clipDoc.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: clipDoc.bottomAnchor)
        ])

        scrollView.documentView = clipDoc
        effectView.addSubview(scrollView)
        panel.contentView = effectView

        effectView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 10),
            scrollView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -10),
            scrollView.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 10),
            scrollView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -10)
        ])
    }

    private func rebuildContents(
        windows: [WindowItem],
        displays: [DisplaySpacesDescriptor],
        selectedIndex: Int,
        config: SwitcherConfig
    ) {
        for view in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        rowViews.removeAll()
        cardViews.removeAll()

        if windows.isEmpty {
            let emptyLabel = NSTextField(labelWithString: "No switchable windows open")
            emptyLabel.font = .systemFont(ofSize: 13, weight: .medium)
            emptyLabel.textColor = .secondaryLabelColor
            emptyLabel.alignment = .center
            emptyLabel.translatesAutoresizingMaskIntoConstraints = false
            let box = NSView()
            box.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(emptyLabel)
            NSLayoutConstraint.activate([
                box.widthAnchor.constraint(equalToConstant: 540),
                box.heightAnchor.constraint(equalToConstant: 52),
                emptyLabel.centerXAnchor.constraint(equalTo: box.centerXAnchor),
                emptyLabel.centerYAnchor.constraint(equalTo: box.centerYAnchor)
            ])
            contentStack.addArrangedSubview(box)
            panel.setContentSize(NSSize(width: 560, height: 72))
            return
        }

        switch config.displayMode {
        case .iconsAndTitles:
            buildListLayout(windows: windows, displays: displays, selectedIndex: selectedIndex, config: config)
        case .thumbnails:
            buildThumbnailGridLayout(windows: windows, displays: displays, selectedIndex: selectedIndex, config: config)
        }
    }

    private func buildListLayout(
        windows: [WindowItem],
        displays: [DisplaySpacesDescriptor],
        selectedIndex: Int,
        config: SwitcherConfig
    ) {
        let panelWidth: CGFloat = 580
        let contentWidth = panelWidth - 20

        for (index, item) in windows.enumerated() {
            let row = SwitcherRowView(
                rowIndex: index,
                item: item,
                icon: iconForApp(item: item),
                badgeText: item.spaceBadge(in: displays),
                showBadge: config.showSpaceBadges
            )
            row.translatesAutoresizingMaskIntoConstraints = false
            row.isSelected = (index == selectedIndex)
            row.onHover = { [weak controller] idx in
                controller?.handleHoveredRow(index: idx)
            }
            row.onClick = { [weak controller] idx in
                controller?.handleClickedRow(index: idx)
            }
            contentStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true
            rowViews.append(row)
        }

        let maxVisibleRows = 9
        let visibleRows = min(windows.count, maxVisibleRows)
        let desiredHeight = CGFloat(visibleRows) * 50 + CGFloat(max(0, visibleRows - 1)) * 4 + 20
        panel.setContentSize(NSSize(width: panelWidth, height: desiredHeight))
    }

    private func buildThumbnailGridLayout(
        windows: [WindowItem],
        displays: [DisplaySpacesDescriptor],
        selectedIndex: Int,
        config: SwitcherConfig
    ) {
        let columns = min(4, max(1, windows.count))
        let rowCount = Int(ceil(Double(windows.count) / Double(columns)))
        var currentRowStack: NSStackView?

        for (index, item) in windows.enumerated() {
            if index % columns == 0 {
                let rowStack = NSStackView()
                rowStack.orientation = .horizontal
                rowStack.alignment = .centerY
                rowStack.spacing = 8
                contentStack.addArrangedSubview(rowStack)
                currentRowStack = rowStack
            }

            let card = SwitcherThumbnailCardView(
                rowIndex: index,
                item: item,
                icon: iconForApp(item: item),
                badgeText: item.spaceBadge(in: displays),
                showBadge: config.showSpaceBadges
            )
            card.isSelected = (index == selectedIndex)
            card.onHover = { [weak controller] idx in
                controller?.handleHoveredRow(index: idx)
            }
            card.onClick = { [weak controller] idx in
                controller?.handleClickedRow(index: idx)
            }
            currentRowStack?.addArrangedSubview(card)
            cardViews.append(card)
        }

        let panelWidth = CGFloat(columns) * 210 + CGFloat(max(0, columns - 1)) * 8 + 20
        let visibleGridRows = min(3, rowCount)
        let panelHeight = CGFloat(visibleGridRows) * 162 + CGFloat(max(0, visibleGridRows - 1)) * 8 + 20
        panel.setContentSize(NSSize(width: panelWidth, height: panelHeight))
    }

    private func loadThumbnailsAsync(windows: [WindowItem]) {
        thumbnailLoadTask = Task { @MainActor [weak self, weak controller] in
            guard let self, let controller else { return }
            for (index, item) in windows.enumerated() {
                guard !Task.isCancelled else { return }
                if let cached = await controller.cachedThumbnailIfReady(for: item.id) {
                    if index < self.cardViews.count {
                        self.cardViews[index].setPreviewImage(cached)
                    }
                    continue
                }
                if let fresh = await controller.thumbnail(for: item.id), !Task.isCancelled {
                    if index < self.cardViews.count {
                        self.cardViews[index].setPreviewImage(fresh)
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
            return NSScreen.main ?? NSScreen.screens.first
        }
    }

    private func iconForApp(item: WindowItem) -> NSImage {
        let key = item.bundleIdentifier ?? "pid-\(item.pid)"
        if let cached = iconCache[key] {
            return cached
        }
        if let icon = NSRunningApplication(processIdentifier: item.pid)?.icon {
            iconCache[key] = icon
            return icon
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }
}
