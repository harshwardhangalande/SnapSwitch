import AppKit
import SnapSwitchCore

@MainActor
final class PeekPanelController {
    private let panel: NSPanel
    private let effectView = NSVisualEffectView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let badgeContainer = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "E / ` / Space / Esc to close • Release to switch")
    private let previewContainer = NSView()
    private let previewImageView = NSImageView()
    private let fallbackIconView = NSImageView()
    private let fallbackCaptionLabel = NSTextField(labelWithString: "")

    private weak var controller: SnapSwitchController?
    private var loadTask: Task<Void, Never>?
    private var currentWindowID: WindowID?

    var panelWindowID: WindowID? {
        WindowEnumerator.validWindowID(fromWindowNumber: panel.windowNumber)
    }

    init(controller: SnapSwitchController) {
        self.controller = controller
        self.panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 500),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        configurePanel()
    }

    func show(
        window item: WindowItem,
        displays: [DisplaySpacesDescriptor],
        screenTarget: SwitcherScreenTarget,
        screenRecordingGranted: Bool,
        screenRecordingNeedsRelaunch: Bool,
        seedImage: CGImage?,
        relativeToSwitcherWindowNumber switcherWindowNumber: Int?
    ) {
        loadTask?.cancel()
        currentWindowID = item.id

        let screen = resolveScreen(target: screenTarget) ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panelSize = computePanelSize(forWindowBounds: item.bounds, in: visibleFrame)

        panel.setContentSize(panelSize)
        effectView.frame = NSRect(origin: .zero, size: panelSize)
        let origin = NSPoint(
            x: visibleFrame.midX - panelSize.width / 2.0,
            y: visibleFrame.midY - panelSize.height / 2.0
        )
        panel.setFrameOrigin(origin)

        let icon = resolveAppIcon(for: item)
        iconView.image = icon
        titleLabel.stringValue = item.displayTitle

        if let badgeText = item.spaceBadge(in: displays), !badgeText.isEmpty {
            badgeLabel.stringValue = badgeText
            badgeContainer.isHidden = false
        } else {
            badgeContainer.isHidden = true
        }

        fallbackIconView.image = icon
        if !screenRecordingGranted {
            fallbackCaptionLabel.stringValue = "Enable Screen Recording in Settings for live Peek previews"
        } else if screenRecordingNeedsRelaunch {
            fallbackCaptionLabel.stringValue = "Relaunch SnapSwitch to activate live Peek previews"
        } else if item.isMinimized {
            fallbackCaptionLabel.stringValue = "Minimized — preview unavailable"
        } else {
            fallbackCaptionLabel.stringValue = item.appName
        }

        if screenRecordingGranted, let seedImage {
            setPreviewImage(seedImage)
        } else {
            previewImageView.image = nil
            previewImageView.isHidden = true
            fallbackIconView.isHidden = false
            fallbackCaptionLabel.isHidden = false
        }

        if let switcherWindowNumber, switcherWindowNumber > 0 {
            panel.order(.above, relativeTo: switcherWindowNumber)
        } else {
            panel.orderFrontRegardless()
        }

        guard screenRecordingGranted && !screenRecordingNeedsRelaunch else {
            return
        }

        let targetID = item.id
        loadTask = Task { @MainActor [weak self, weak controller] in
            guard let self, let controller else { return }
            if seedImage == nil,
               let cached = await controller.cachedThumbnailIfReady(for: targetID, expectedBounds: item.bounds) {
                guard !Task.isCancelled, self.currentWindowID == targetID else { return }
                self.setPreviewImage(cached)
            }
            if let highRes = await controller.highResPreview(for: item) {
                guard !Task.isCancelled, self.currentWindowID == targetID else { return }
                self.setPreviewImage(highRes)
            }
        }
    }

    func hide() {
        loadTask?.cancel()
        loadTask = nil
        currentWindowID = nil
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

        effectView.translatesAutoresizingMaskIntoConstraints = true
        effectView.autoresizingMask = [.width, .height]
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 18
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        effectView.layer?.masksToBounds = true

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .white.withAlphaComponent(0.96)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        badgeContainer.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.wantsLayer = true
        badgeContainer.layer?.cornerRadius = 6
        badgeContainer.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        badgeContainer.setContentHuggingPriority(.required, for: .horizontal)
        badgeContainer.setContentCompressionResistancePriority(.required, for: .horizontal)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        badgeLabel.textColor = .white.withAlphaComponent(0.9)
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgeContainer.addSubview(badgeLabel)

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = .systemFont(ofSize: 11, weight: .regular)
        hintLabel.textColor = .white.withAlphaComponent(0.58)
        hintLabel.setContentHuggingPriority(.required, for: .horizontal)
        hintLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        previewContainer.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.wantsLayer = true
        previewContainer.layer?.cornerRadius = 10
        previewContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.28).cgColor
        previewContainer.layer?.masksToBounds = true

        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.isHidden = true

        fallbackIconView.translatesAutoresizingMaskIntoConstraints = false
        fallbackIconView.imageScaling = .scaleProportionallyUpOrDown

        fallbackCaptionLabel.translatesAutoresizingMaskIntoConstraints = false
        fallbackCaptionLabel.font = .systemFont(ofSize: 12, weight: .medium)
        fallbackCaptionLabel.textColor = .secondaryLabelColor
        fallbackCaptionLabel.alignment = .center

        previewContainer.addSubview(previewImageView)
        previewContainer.addSubview(fallbackIconView)
        previewContainer.addSubview(fallbackCaptionLabel)

        effectView.addSubview(iconView)
        effectView.addSubview(titleLabel)
        effectView.addSubview(badgeContainer)
        effectView.addSubview(hintLabel)
        effectView.addSubview(previewContainer)
        panel.contentView = effectView

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 16),
            iconView.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 13),
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 7),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -7),
            badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 2),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -2),

            badgeContainer.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 10),
            badgeContainer.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            hintLabel.leadingAnchor.constraint(greaterThanOrEqualTo: badgeContainer.trailingAnchor, constant: 12),
            hintLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -16),
            hintLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            previewContainer.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 14),
            previewContainer.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -14),
            previewContainer.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 12),
            previewContainer.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -14),

            previewImageView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            previewImageView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            previewImageView.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            previewImageView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),

            fallbackIconView.centerXAnchor.constraint(equalTo: previewContainer.centerXAnchor),
            fallbackIconView.centerYAnchor.constraint(equalTo: previewContainer.centerYAnchor, constant: -12),
            fallbackIconView.widthAnchor.constraint(equalToConstant: 64),
            fallbackIconView.heightAnchor.constraint(equalToConstant: 64),

            fallbackCaptionLabel.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 16),
            fallbackCaptionLabel.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -16),
            fallbackCaptionLabel.topAnchor.constraint(equalTo: fallbackIconView.bottomAnchor, constant: 10)
        ])
    }

    private func setPreviewImage(_ cgImage: CGImage) {
        previewImageView.image = NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
        previewImageView.isHidden = false
        fallbackIconView.isHidden = true
        fallbackCaptionLabel.isHidden = true
    }

    private func computePanelSize(forWindowBounds bounds: CGRect, in visibleFrame: NSRect) -> NSSize {
        let maxW = max(460, visibleFrame.width * 0.66)
        let maxH = max(320, visibleFrame.height * 0.68)
        let chromeW: CGFloat = 28
        let chromeH: CGFloat = 61
        let maxPreviewW = maxW - chromeW
        let maxPreviewH = maxH - chromeH

        let aspect: CGFloat
        if bounds.width > 10 && bounds.height > 10 {
            aspect = min(max(bounds.width / bounds.height, 0.72), 2.15)
        } else {
            aspect = 1.6
        }

        var previewW = maxPreviewW
        var previewH = previewW / aspect
        if previewH > maxPreviewH {
            previewH = maxPreviewH
            previewW = previewH * aspect
        }
        previewW = max(420, previewW.rounded())
        previewH = max(260, previewH.rounded())
        return NSSize(width: previewW + chromeW, height: previewH + chromeH)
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

    private func resolveAppIcon(for item: WindowItem) -> NSImage {
        let runningApp = NSRunningApplication(processIdentifier: item.pid)
        if let bundleURL = runningApp?.bundleURL {
            let icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
            if !icon.representations.isEmpty { return icon }
        }
        if let bundleID = item.bundleIdentifier,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            if !icon.representations.isEmpty { return icon }
        }
        if let icon = runningApp?.icon, !icon.representations.isEmpty {
            return icon
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }
}
