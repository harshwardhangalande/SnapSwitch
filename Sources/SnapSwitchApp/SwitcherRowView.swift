import AppKit
import SnapSwitchCore

@MainActor
final class SwitcherRowView: NSView {
    let rowIndex: Int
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
        rowIndex: Int,
        item: WindowItem,
        icon: NSImage,
        badgeText: String?,
        showBadge: Bool
    ) {
        self.rowIndex = rowIndex
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.borderWidth = 1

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
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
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

                badgeContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
                badgeContainer.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])

            trailingAnchorTarget = badgeContainer.leadingAnchor
            trailingPadding = -10
        }

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 50),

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
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.28).cgColor
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderColor = NSColor.clear.cgColor
        }
    }
}

@MainActor
final class SwitcherThumbnailCardView: NSView {
    let rowIndex: Int
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let previewImageView = NSImageView()
    private let placeholderLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")
    private var trackingAreaRef: NSTrackingArea?

    var isSelected: Bool = false {
        didSet {
            guard oldValue != isSelected else { return }
            updateSelectionAppearance()
        }
    }

    init(
        rowIndex: Int,
        item: WindowItem,
        icon: NSImage,
        badgeText: String?,
        showBadge: Bool
    ) {
        self.rowIndex = rowIndex
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1.5

        setupUI(item: item, icon: icon, badgeText: badgeText, showBadge: showBadge)
        updateSelectionAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setPreviewImage(_ cgImage: CGImage) {
        let size = NSSize(width: cgImage.width, height: cgImage.height)
        previewImageView.image = NSImage(cgImage: cgImage, size: size)
        placeholderLabel.isHidden = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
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
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1

        let previewBox = NSView()
        previewBox.translatesAutoresizingMaskIntoConstraints = false
        previewBox.wantsLayer = true
        previewBox.layer?.cornerRadius = 6
        previewBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.18).cgColor
        previewBox.layer?.masksToBounds = true

        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.imageScaling = .scaleProportionallyUpOrDown

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.stringValue = item.appName
        placeholderLabel.font = .systemFont(ofSize: 11, weight: .medium)
        placeholderLabel.textColor = .tertiaryLabelColor
        placeholderLabel.alignment = .center

        previewBox.addSubview(previewImageView)
        previewBox.addSubview(placeholderLabel)

        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(previewBox)

        if showBadge, let badgeText, !badgeText.isEmpty {
            badgeLabel.translatesAutoresizingMaskIntoConstraints = false
            badgeLabel.stringValue = badgeText
            badgeLabel.font = .systemFont(ofSize: 10, weight: .medium)
            badgeLabel.textColor = .secondaryLabelColor
            addSubview(badgeLabel)

            NSLayoutConstraint.activate([
                badgeLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
                badgeLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
            ])
        }

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 210),
            heightAnchor.constraint(equalToConstant: 162),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            previewBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            previewBox.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            previewBox.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 8),
            previewBox.bottomAnchor.constraint(equalTo: bottomAnchor, constant: showBadge ? -24 : -10),

            previewImageView.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor),
            previewImageView.trailingAnchor.constraint(equalTo: previewBox.trailingAnchor),
            previewImageView.topAnchor.constraint(equalTo: previewBox.topAnchor),
            previewImageView.bottomAnchor.constraint(equalTo: previewBox.bottomAnchor),

            placeholderLabel.centerXAnchor.constraint(equalTo: previewBox.centerXAnchor),
            placeholderLabel.centerYAnchor.constraint(equalTo: previewBox.centerYAnchor)
        ])
    }

    private func updateSelectionAppearance() {
        if isSelected {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
        } else {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.04).cgColor
            layer?.borderColor = NSColor.clear.cgColor
        }
    }
}
