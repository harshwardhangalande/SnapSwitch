import AppKit
import CoreGraphics
import CoreImage
import SnapSwitchCore

@MainActor
enum ImageBlurRenderer {
    private static let context = CIContext(options: [.useSoftwareRenderer: false])
    // Don't retain the unblurred source or return its pixels if Core Image fails.
    static func blurredImage(
        from image: CGImage,
        maxPixelDimension: CGFloat = 180,
        radius: Double = 14
    ) -> CGImage? {
        let srcW = CGFloat(image.width)
        let srcH = CGFloat(image.height)
        guard srcW > 0, srcH > 0 else { return nil }

        let scale = min(1.0, maxPixelDimension / max(srcW, srcH))
        let targetW = max(8, Int((srcW * scale).rounded()))
        let targetH = max(8, Int((srcH * scale).rounded()))

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let downCtx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        downCtx.interpolationQuality = .low
        downCtx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        guard let smallImage = downCtx.makeImage() else {
            return nil
        }

        let ciInput = CIImage(cgImage: smallImage)
        let extent = ciInput.extent
        let clamped = ciInput.clampedToExtent()
        guard let filter = CIFilter(name: "CIGaussianBlur") else {
            return nil
        }
        filter.setValue(clamped, forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: extent),
              let result = context.createCGImage(output, from: extent) else {
            return nil
        }

        return result
    }

    static func makePrivacyOverlayBadge(compact: Bool) -> NSView {
        let overlay = NSView()
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.wantsLayer = true
        overlay.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.24).cgColor

        let pill = NSView()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.wantsLayer = true
        pill.layer?.cornerRadius = compact ? 9 : 13
        pill.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.58).cgColor
        pill.layer?.borderWidth = 0.75
        pill.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor

        let lockView = NSImageView()
        lockView.translatesAutoresizingMaskIntoConstraints = false
        if let sym = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Privacy Blur") {
            sym.isTemplate = true
            lockView.image = sym
        }
        lockView.contentTintColor = .white.withAlphaComponent(0.92)

        let label = NSTextField(labelWithString: compact ? "Private" : "Blurred for Privacy")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: compact ? 10 : 12, weight: .semibold)
        label.textColor = .white.withAlphaComponent(0.94)

        pill.addSubview(lockView)
        pill.addSubview(label)
        overlay.addSubview(pill)

        let iconSize: CGFloat = compact ? 11 : 13
        NSLayoutConstraint.activate([
            pill.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            pill.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),

            lockView.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: compact ? 7 : 10),
            lockView.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            lockView.widthAnchor.constraint(equalToConstant: iconSize),
            lockView.heightAnchor.constraint(equalToConstant: iconSize),

            label.leadingAnchor.constraint(equalTo: lockView.trailingAnchor, constant: compact ? 4 : 6),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: compact ? -8 : -11),
            label.topAnchor.constraint(equalTo: pill.topAnchor, constant: compact ? 3 : 5),
            label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: compact ? -3 : -5)
        ])

        return overlay
    }
}
