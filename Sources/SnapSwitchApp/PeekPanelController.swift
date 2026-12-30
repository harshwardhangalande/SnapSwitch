import AppKit
import QuartzCore
import SnapSwitchCore

@MainActor
final class PeekPanelController {
    private let panel: NSPanel
    private let hostView = NSView()
    private let effectView = NSVisualEffectView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let badgeContainer = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let previewContainer = NSView()
    private let previewImageView = NSImageView()
    private let privacyOverlay = ImageBlurRenderer.makePrivacyOverlayBadge(compact: false)
    private let fallbackIconView = NSImageView()
    private let fallbackCaptionLabel = NSTextField(labelWithString: "")

    private weak var controller: SnapSwitchController?
    private var loadTask: Task<Void, Never>?
    private var currentWindowID: WindowID?
    private var isCurrentBlurred = false
    private var isShowing = false
    private var animationGeneration = 0
    private var lastSourceRectInScreen: NSRect?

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
        isPrivacyBlurred: Bool = false,
        sourceRectInScreen: NSRect? = nil,
        relativeToSwitcherWindowNumber switcherWindowNumber: Int?
    ) {
        loadTask?.cancel()
        let wasHidden = !isShowing
        isShowing = true
        animationGeneration += 1
        currentWindowID = item.id
        isCurrentBlurred = isPrivacyBlurred
        privacyOverlay.isHidden = true
        if let sourceRectInScreen {
            lastSourceRectInScreen = sourceRectInScreen
        }

        let screen = resolveScreen(target: screenTarget) ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panelSize = computePanelSize(forWindowBounds: item.bounds, in: visibleFrame)

        panel.minSize = panelSize
        panel.maxSize = panelSize
        let safeFrame = visibleFrame.insetBy(dx: 16, dy: 16)
        let rawOriginX = visibleFrame.midX - panelSize.width / 2.0
        let rawOriginY = visibleFrame.midY - panelSize.height / 2.0
        let clampedX = min(max(rawOriginX, safeFrame.minX), max(safeFrame.minX, safeFrame.maxX - panelSize.width))
        let clampedY = min(max(rawOriginY, safeFrame.minY), max(safeFrame.minY, safeFrame.maxY - panelSize.height))
        let targetFrame = NSRect(x: clampedX, y: clampedY, width: panelSize.width, height: panelSize.height)
        panel.setFrame(targetFrame, display: true)
        hostView.frame = NSRect(origin: .zero, size: panelSize)
        effectView.frame = NSRect(origin: .zero, size: panelSize)

        let icon = resolveAppIcon(for: item)
        iconView.image = icon
        titleLabel.stringValue = item.forDisplay(protected: isPrivacyBlurred).displayTitle

        if let badgeText = item.spaceBadge(in: displays), !badgeText.isEmpty {
            badgeLabel.stringValue = badgeText
            badgeContainer.isHidden = false
        } else {
            badgeLabel.stringValue = ""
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
            privacyOverlay.isHidden = true
            fallbackIconView.isHidden = false
            fallbackCaptionLabel.isHidden = false
        }

        effectView.layer?.removeAllAnimations()
        if wasHidden {
            let startTransform = makeZoomTransform(
                panelSize: panelSize,
                targetFrame: targetFrame,
                sourceRectInScreen: sourceRectInScreen,
                scale: 0.78
            )
            if let switcherWindowNumber, switcherWindowNumber > 0 {
                panel.order(.above, relativeTo: switcherWindowNumber)
            } else {
                panel.orderFrontRegardless()
            }
            animateIn(from: startTransform)
        } else {
            resetVisualState()
            if let switcherWindowNumber, switcherWindowNumber > 0 {
                panel.order(.above, relativeTo: switcherWindowNumber)
            } else {
                panel.orderFrontRegardless()
            }
        }

        guard screenRecordingGranted && !screenRecordingNeedsRelaunch else {
            return
        }

        let targetID = item.id
        loadTask = Task { @MainActor [weak self, weak controller] in
            guard let self, let controller else { return }
            if seedImage == nil,
               let cached = await controller.cachedThumbnailIfReady(for: item) {
                guard !Task.isCancelled, self.currentWindowID == targetID else { return }
                self.setPreviewImage(cached)
            }
            if let highRes = await controller.highResPreview(for: item) {
                guard !Task.isCancelled, self.currentWindowID == targetID else { return }
                self.setPreviewImage(highRes)
            }
        }
    }

    func hide(animated: Bool = false) {
        loadTask?.cancel()
        loadTask = nil
        currentWindowID = nil
        animationGeneration += 1
        let gen = animationGeneration

        let wasVisible = isShowing || panel.isVisible
        isShowing = false
        guard wasVisible else {
            panel.orderOut(nil)
            previewImageView.image = nil
            return
        }

        guard animated,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let layer = effectView.layer else {
            effectView.layer?.removeAllAnimations()
            resetVisualState()
            panel.orderOut(nil)
            previewImageView.image = nil
            return
        }

        let targetTransform = makeZoomTransform(
            panelSize: effectView.bounds.size,
            targetFrame: panel.frame,
            sourceRectInScreen: lastSourceRectInScreen,
            scale: 0.84
        )
        let currentTransform = layer.presentation()?.transform ?? layer.transform
        let currentOpacity = layer.presentation()?.opacity ?? layer.opacity

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.animationGeneration == gen else { return }
                self.effectView.layer?.removeAllAnimations()
                self.resetVisualState()
                self.panel.orderOut(nil)
                self.previewImageView.image = nil
            }
        }

        let scaleAnim = CABasicAnimation(keyPath: "transform")
        scaleAnim.fromValue = currentTransform
        scaleAnim.toValue = targetTransform
        scaleAnim.duration = 0.13
        scaleAnim.timingFunction = CAMediaTimingFunction(name: .easeIn)

        let fadeAnim = CABasicAnimation(keyPath: "opacity")
        fadeAnim.fromValue = currentOpacity
        fadeAnim.toValue = 0.0
        fadeAnim.duration = 0.12
        fadeAnim.timingFunction = CAMediaTimingFunction(name: .easeIn)

        layer.transform = targetTransform
        layer.opacity = 0.0
        layer.add(scaleAnim, forKey: "peekZoomOut")
        layer.add(fadeAnim, forKey: "peekFadeOut")
        CATransaction.commit()
    }

    private func animateIn(from startTransform: CATransform3D) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let layer = effectView.layer else {
            resetVisualState()
            return
        }

        let gen = animationGeneration
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.animationGeneration == gen else { return }
                self.panel.invalidateShadow()
            }
        }

        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = startTransform
        spring.toValue = CATransform3DIdentity
        spring.mass = 0.65
        spring.stiffness = 380
        spring.damping = 29
        spring.initialVelocity = 2.0
        spring.duration = spring.settlingDuration

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.0
        fade.toValue = 1.0
        fade.duration = 0.13
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)

        layer.transform = CATransform3DIdentity
        layer.opacity = 1.0
        layer.add(spring, forKey: "peekZoomIn")
        layer.add(fade, forKey: "peekFadeIn")
        CATransaction.commit()
    }

    private func resetVisualState() {
        effectView.layer?.transform = CATransform3DIdentity
        effectView.layer?.opacity = 1.0
    }

    private func makeZoomTransform(
        panelSize: NSSize,
        targetFrame: NSRect,
        sourceRectInScreen: NSRect?,
        scale: CGFloat
    ) -> CATransform3D {
        let cx = panelSize.width / 2.0
        let cy = panelSize.height / 2.0
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        if let src = sourceRectInScreen {
            dx = min(max((src.midX - targetFrame.midX) * 0.16, -72), 72)
            dy = min(max((src.midY - targetFrame.midY) * 0.16, -56), 56)
        }
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, cx + dx, cy + dy, 0)
        t = CATransform3DScale(t, scale, scale, 1.0)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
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

        hostView.translatesAutoresizingMaskIntoConstraints = true
        hostView.autoresizingMask = [.width, .height]
        hostView.wantsLayer = true
        hostView.layer?.backgroundColor = NSColor.clear.cgColor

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

        previewContainer.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.wantsLayer = true
        previewContainer.layer?.cornerRadius = 10
        previewContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.28).cgColor
        previewContainer.layer?.masksToBounds = true

        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.isEditable = false
        previewImageView.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        previewImageView.setContentCompressionResistancePriority(.init(1), for: .vertical)
        previewImageView.setContentHuggingPriority(.init(1), for: .horizontal)
        previewImageView.setContentHuggingPriority(.init(1), for: .vertical)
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
        privacyOverlay.isHidden = true
        previewContainer.addSubview(privacyOverlay)

        effectView.addSubview(iconView)
        effectView.addSubview(titleLabel)
        effectView.addSubview(badgeContainer)
        effectView.addSubview(previewContainer)
        hostView.addSubview(effectView)
        panel.contentView = hostView

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 16),
            iconView.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 13),
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeContainer.leadingAnchor, constant: -12),

            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 8),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -8),
            badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 2.5),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -2.5),

            badgeContainer.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -16),
            badgeContainer.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            previewContainer.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 14),
            previewContainer.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -14),
            previewContainer.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 12),
            previewContainer.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -14),

            previewImageView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            previewImageView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            previewImageView.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            previewImageView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),

            privacyOverlay.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            privacyOverlay.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            privacyOverlay.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            privacyOverlay.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),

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
        let displayImage: CGImage
        if isCurrentBlurred {
            guard let blurred = ImageBlurRenderer.blurredImage(from: cgImage, maxPixelDimension: 220, radius: 16) else {
                previewImageView.image = nil
                previewImageView.isHidden = true
                privacyOverlay.isHidden = false
                return
            }
            displayImage = blurred
        } else {
            displayImage = cgImage
        }
        previewImageView.image = NSImage(
            cgImage: displayImage,
            size: NSSize(width: displayImage.width, height: displayImage.height)
        )
        previewImageView.isHidden = false
        fallbackIconView.isHidden = true
        fallbackCaptionLabel.isHidden = true
        privacyOverlay.isHidden = !isCurrentBlurred
    }

    private func computePanelSize(forWindowBounds bounds: CGRect, in visibleFrame: NSRect) -> NSSize {
        let maxW = max(420, min(visibleFrame.width * 0.66, visibleFrame.width - 48))
        let maxH = max(300, min(visibleFrame.height * 0.68, visibleFrame.height - 48))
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
        previewW = max(min(420, maxPreviewW), previewW.rounded())
        previewH = max(min(260, maxPreviewH), previewH.rounded())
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
