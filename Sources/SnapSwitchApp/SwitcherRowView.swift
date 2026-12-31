import AppKit
import SnapSwitchCore

// AppKit sends mouseEntered when Peek uncovers a stationary pointer.
// Only pointer travel should override a keyboard selection.
private extension NSEvent {
    var movedPointer: Bool { deltaX != 0 || deltaY != 0 }
}

@MainActor
final class SwitcherRowView: NSView {
    let rowIndex: Int
    private let shortcut: Int?
    private let pinned: Bool
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let badgeContainer = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private var trackingAreaRef: NSTrackingArea?

    var isSelected: Bool = false {
        didSet {
            guard oldValue != isSelected else { return }
            updateSelectionAppearance()
        }
    }

    init(
        frame: NSRect,
        rowIndex: Int,
        shortcut: Int?,
        pinned: Bool,
        item: WindowItem,
        icon: NSImage,
        badgeText: String?,
        showBadge: Bool
    ) {
        self.rowIndex = rowIndex
        self.shortcut = shortcut
        self.pinned = pinned
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 2

        if item.isApplicationOnly {
            installApplicationIcon(icon, name: item.appName, size: SwitcherLayoutCalculator.applicationIconSize(in: frame))
            updateSelectionAppearance()
            return
        }
        setupUI(item: item, icon: icon, badgeText: badgeText, showBadge: showBadge)
        updateSelectionAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard !isSelected, event.movedPointer else { return }
        onHover?(rowIndex)
    }

    override func mouseDown(with event: NSEvent) {
        onClick?(rowIndex)
    }

    private func setupUI(
        item: WindowItem,
        icon: NSImage,
        badgeText: String?,
        showBadge: Bool
    ) {
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyUpOrDown

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.stringValue = item.displayTitle
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        let subtitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Application Window"
            : item.appName
        subtitleLabel.stringValue = subtitle
        subtitleLabel.font = .systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.maximumNumberOfLines = 1

        let textStack = NSStackView(views: [titleLabel, subtitleLabel])
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1

        addSubview(iconView)
        addSubview(textStack)

        var trailingAnchorTarget: NSLayoutXAxisAnchor = trailingAnchor
        var trailingPadding: CGFloat = -12

        if let shortcut {
            let numberBadge = Self.makeShortcutBadge(number: shortcut, pinned: pinned)
            addSubview(numberBadge)
            NSLayoutConstraint.activate([
                numberBadge.trailingAnchor.constraint(equalTo: trailingAnchorTarget, constant: trailingPadding),
                numberBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
                numberBadge.widthAnchor.constraint(equalToConstant: 18),
                numberBadge.heightAnchor.constraint(equalToConstant: 18)
            ])
            trailingAnchorTarget = numberBadge.leadingAnchor
            trailingPadding = -8
        }

        if showBadge, let badgeText, !badgeText.isEmpty {
            badgeContainer.translatesAutoresizingMaskIntoConstraints = false
            badgeContainer.wantsLayer = true
            badgeContainer.layer?.cornerRadius = 6
            badgeContainer.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor

            badgeLabel.translatesAutoresizingMaskIntoConstraints = false
            badgeLabel.stringValue = badgeText
            badgeLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
            badgeLabel.textColor = .secondaryLabelColor
            badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            badgeLabel.setContentHuggingPriority(.required, for: .horizontal)

            badgeContainer.addSubview(badgeLabel)
            addSubview(badgeContainer)

            NSLayoutConstraint.activate([
                badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 7),
                badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -7),
                badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 3),
                badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -3),

                badgeContainer.trailingAnchor.constraint(equalTo: trailingAnchorTarget, constant: trailingPadding),
                badgeContainer.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])

            trailingAnchorTarget = badgeContainer.leadingAnchor
            trailingPadding = -10
        }

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 30),
            iconView.heightAnchor.constraint(equalToConstant: 30),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 11),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchorTarget, constant: trailingPadding),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    private func updateSelectionAppearance() {
        if isSelected {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor
            layer?.borderColor = NSColor.controlAccentColor.cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderColor = NSColor.clear.cgColor
        }
    }

    static func makeShortcutBadge(number: Int, pinned: Bool) -> NSView {
        let badge = NSView()
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 5
        badge.layer?.backgroundColor = pinned ? NSColor.controlAccentColor.cgColor : NSColor.black.withAlphaComponent(0.62).cgColor
        badge.toolTip = pinned ? "Pinned to \(number)" : "Press \(number) to switch"
        badge.layer?.borderWidth = 0.75
        badge.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor

        let label = NSTextField(labelWithString: "\(number)")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        label.textColor = .white.withAlphaComponent(0.92)
        label.alignment = .center
        badge.addSubview(label)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: badge.centerYAnchor)
        ])
        return badge
    }
}

@MainActor
final class SwitcherThumbnailCardView: NSView {
    let rowIndex: Int
    private let shortcut: Int?
    private let pinned: Bool
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let statusSymbolView = NSImageView()

    private let previewBox = NSView()
    private let previewImageView = NSImageView()
    private let privacyOverlay = ImageBlurRenderer.makePrivacyOverlayBadge(compact: true)
    private let fallbackIconView = NSImageView()
    private let fallbackCaptionLabel = NSTextField(labelWithString: "")
    private var trackingAreaRef: NSTrackingArea?

    var isSelected: Bool = false {
        didSet {
            guard oldValue != isSelected else { return }
            updateSelectionAppearance()
        }
    }

    init(
        frame: NSRect,
        rowIndex: Int,
        shortcut: Int?,
        pinned: Bool,
        item: WindowItem,
        icon: NSImage,
        displays: [DisplaySpacesDescriptor],
        showBadge: Bool,
        screenRecordingGranted: Bool
    ) {
        self.rowIndex = rowIndex
        self.shortcut = shortcut
        self.pinned = pinned
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth = 3.0

        if item.isApplicationOnly {
            installApplicationIcon(icon, name: item.appName, size: SwitcherLayoutCalculator.applicationIconSize(in: frame))
            updateSelectionAppearance()
            return
        }
        setupUI(
            item: item,
            icon: icon,
            displays: displays,
            showBadge: showBadge,
            screenRecordingGranted: screenRecordingGranted
        )
        updateSelectionAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setPreviewImage(_ cgImage: CGImage, isPrivacyBlurred: Bool = false) {
        let size = NSSize(width: cgImage.width, height: cgImage.height)
        previewImageView.image = NSImage(cgImage: cgImage, size: size)
        previewImageView.isHidden = false
        fallbackIconView.isHidden = true
        fallbackCaptionLabel.isHidden = true
        privacyOverlay.isHidden = !isPrivacyBlurred
    }

    func setPrivacyBlurred(_ blurred: Bool) {
        privacyOverlay.isHidden = !blurred
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard !isSelected, event.movedPointer else { return }
        onHover?(rowIndex)
    }

    override func mouseDown(with event: NSEvent) {
        onClick?(rowIndex)
    }

    private func setupUI(
        item: WindowItem,
        icon: NSImage,
        displays: [DisplaySpacesDescriptor],
        showBadge: Bool,
        screenRecordingGranted: Bool
    ) {
        let pad = SwitcherLayoutCalculator.cardInnerPadding

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyUpOrDown

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.stringValue = item.displayTitle
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.textColor = .white.withAlphaComponent(0.95)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1

        previewBox.translatesAutoresizingMaskIntoConstraints = false
        previewBox.wantsLayer = true
        previewBox.layer?.cornerRadius = 6
        previewBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.24).cgColor
        previewBox.layer?.masksToBounds = true

        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.isEditable = false
        previewImageView.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        previewImageView.setContentCompressionResistancePriority(.init(1), for: .vertical)
        previewImageView.setContentHuggingPriority(.init(1), for: .horizontal)
        previewImageView.setContentHuggingPriority(.init(1), for: .vertical)
        previewImageView.isHidden = true

        fallbackIconView.translatesAutoresizingMaskIntoConstraints = false
        fallbackIconView.image = icon
        fallbackIconView.imageScaling = .scaleProportionallyUpOrDown

        fallbackCaptionLabel.translatesAutoresizingMaskIntoConstraints = false
        if !screenRecordingGranted {
            fallbackCaptionLabel.stringValue = "Needs Screen Recording"
        } else if item.isMinimized {
            fallbackCaptionLabel.stringValue = "Minimized"
        } else if item.isHidden {
            fallbackCaptionLabel.stringValue = "Hidden"
        } else {
            fallbackCaptionLabel.stringValue = item.appName
        }
        fallbackCaptionLabel.font = .systemFont(ofSize: 10, weight: .medium)
        fallbackCaptionLabel.textColor = .secondaryLabelColor
        fallbackCaptionLabel.alignment = .center
        fallbackCaptionLabel.lineBreakMode = .byTruncatingTail

        previewBox.addSubview(previewImageView)
        previewBox.addSubview(fallbackIconView)
        previewBox.addSubview(fallbackCaptionLabel)
        privacyOverlay.isHidden = true
        previewBox.addSubview(privacyOverlay)

        if let shortcut {
            let numberBadge = SwitcherRowView.makeShortcutBadge(number: shortcut, pinned: pinned)
            previewBox.addSubview(numberBadge)
            NSLayoutConstraint.activate([
                numberBadge.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: 5),
                numberBadge.bottomAnchor.constraint(equalTo: previewBox.bottomAnchor, constant: -5),
                numberBadge.widthAnchor.constraint(equalToConstant: 18),
                numberBadge.heightAnchor.constraint(equalToConstant: 18)
            ])
        }

        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(previewBox)

        var titleTrailingAnchor: NSLayoutXAxisAnchor = trailingAnchor
        var titleTrailingOffset: CGFloat = -pad

        if showBadge, let symbolName = statusSymbolName(for: item, displays: displays) {
            statusSymbolView.translatesAutoresizingMaskIntoConstraints = false
            if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
                symbol.isTemplate = true
                statusSymbolView.image = symbol
                statusSymbolView.contentTintColor = .white.withAlphaComponent(0.75)
                addSubview(statusSymbolView)

                NSLayoutConstraint.activate([
                    statusSymbolView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
                    statusSymbolView.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
                    statusSymbolView.widthAnchor.constraint(equalToConstant: 14),
                    statusSymbolView.heightAnchor.constraint(equalToConstant: 14)
                ])

                titleTrailingAnchor = statusSymbolView.leadingAnchor
                titleTrailingOffset = -5
            }
        }

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: pad + 2),
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: titleTrailingAnchor, constant: titleTrailingOffset),
            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            previewBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            previewBox.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            previewBox.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 8),
            previewBox.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),

            previewImageView.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor),
            previewImageView.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor),
            previewImageView.topAnchor.constraint(equalTo: previewBox.topAnchor),
            previewImageView.bottomAnchor.constraint(equalTo: previewBox.bottomAnchor),

            privacyOverlay.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor),
            privacyOverlay.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor),
            privacyOverlay.topAnchor.constraint(equalTo: previewBox.topAnchor),
            privacyOverlay.bottomAnchor.constraint(equalTo: previewBox.bottomAnchor),

            fallbackIconView.centerXAnchor.constraint(equalTo: previewBox.centerXAnchor),
            fallbackIconView.centerYAnchor.constraint(equalTo: previewBox.centerYAnchor, constant: -8),
            fallbackIconView.widthAnchor.constraint(equalToConstant: 38),
            fallbackIconView.heightAnchor.constraint(equalToConstant: 38),

            fallbackCaptionLabel.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: 6),
            fallbackCaptionLabel.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: -6),
            fallbackCaptionLabel.topAnchor.constraint(equalTo: fallbackIconView.bottomAnchor, constant: 4)
        ])
    }

    private func statusSymbolName(for item: WindowItem, displays: [DisplaySpacesDescriptor]) -> String? {
        if item.isMinimized {
            return "minus.circle"
        }
        if item.isHidden {
            return "eye.slash.circle"
        }
        if let spaceID = item.primarySpaceID {
            for display in displays {
                if let match = display.spaces.first(where: { $0.id == spaceID }), match.kind == .fullScreen {
                    return "plus.circle"
                }
            }
        }
        return nil
    }

    private func updateSelectionAppearance() {
        if isSelected {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            layer?.borderColor = NSColor.controlAccentColor.cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderColor = NSColor.clear.cgColor
        }
    }
}

private extension NSView {
    func installApplicationIcon(_ icon: NSImage, name: String, size: CGFloat) {
        let view = NSImageView(image: icon)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.translatesAutoresizingMaskIntoConstraints = false
        view.setAccessibilityLabel(name)
        addSubview(view)
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: centerXAnchor),
            view.centerYAnchor.constraint(equalTo: centerYAnchor),
            view.widthAnchor.constraint(equalToConstant: size),
            view.heightAnchor.constraint(equalToConstant: size)
        ])
    }
}
