import CoreGraphics
import Foundation

public enum NavigationDirection: String, Sendable, Equatable {
    case left
    case right
    case up
    case down
}

public struct SwitcherPanelGeometry: Sendable, Equatable {
    public let panelSize: CGSize
    public let scrollFrame: CGRect
    public let documentSize: CGSize
    public let itemFrames: [CGRect]
    public let footerFrame: CGRect?

    public init(
        panelSize: CGSize,
        scrollFrame: CGRect,
        documentSize: CGSize,
        itemFrames: [CGRect],
        footerFrame: CGRect?
    ) {
        self.panelSize = panelSize
        self.scrollFrame = scrollFrame
        self.documentSize = documentSize
        self.itemFrames = itemFrames
        self.footerFrame = footerFrame
    }
}

public enum SwitcherLayoutCalculator {
    public static let listPadding: CGFloat = 14
    public static let rowWidth: CGFloat = 560
    public static let rowHeight: CGFloat = 52
    public static let rowSpacing: CGFloat = 4
    public static let maxVisibleRows: Int = 9

    public static let gridPadding: CGFloat = 20
    public static let cardInnerPadding: CGFloat = 8
    public static let cardHeaderHeight: CGFloat = 28
    public static let previewHeight: CGFloat = 112
    public static let cardHeight: CGFloat = cardInnerPadding + cardHeaderHeight + 6 + previewHeight + cardInnerPadding
    public static let minCardWidth: CGFloat = 132
    public static let maxCardWidth: CGFloat = 240
    public static let cardSpacingX: CGFloat = 10
    public static let cardSpacingY: CGFloat = 12
    public static let maxVisibleGridRows: Int = 3
    public static let footerHeight: CGFloat = 22

    public static func applicationIconSize(in frame: CGRect) -> CGFloat {
        // Fit a 112 pt icon inside the existing 120 pt card, or 44 pt in a list row.
        max(0, min(112, min(frame.width, frame.height) - 8))
    }

    public static func cardWidth(forWindowBounds bounds: CGRect) -> CGFloat {
        let rawAspect: CGFloat
        if bounds.width > 10 && bounds.height > 10 {
            rawAspect = bounds.width / bounds.height
        } else {
            rawAspect = 1.55
        }
        let clampedAspect = min(max(rawAspect, 0.72), 2.0)
        let rawWidth = previewHeight * clampedAspect + cardInnerPadding * 2
        return min(max(rawWidth.rounded(), minCardWidth), maxCardWidth)
    }

    public static func calculate(
        windows: [WindowItem],
        displayMode: SwitcherDisplayMode,
        maxPanelWidth: CGFloat,
        showFooter: Bool,
        options: SwitchingOptions = SwitchingOptions(),
        maxPanelHeight: CGFloat = .greatestFiniteMagnitude
    ) -> SwitcherPanelGeometry {
        calculate(
            windowBounds: windows.map(\.bounds),
            iconOnly: Set(windows.indices.filter { windows[$0].isApplicationOnly }),
            displayMode: displayMode,
            maxPanelWidth: maxPanelWidth,
            showFooter: showFooter, options: options, maxPanelHeight: maxPanelHeight
        )
    }

    public static func calculate(
        windowBounds: [CGRect],
        iconOnly: Set<Int> = [],
        displayMode: SwitcherDisplayMode,
        maxPanelWidth: CGFloat,
        showFooter: Bool,
        options: SwitchingOptions = SwitchingOptions(),
        maxPanelHeight: CGFloat = .greatestFiniteMagnitude
    ) -> SwitcherPanelGeometry {
        let itemCount = windowBounds.count
        let extraFooter = showFooter ? (footerHeight + 8) : 0

        guard itemCount > 0 else {
            let contentWidth = rowWidth
            let contentHeight: CGFloat = 60
            let panelSize = CGSize(
                width: contentWidth + listPadding * 2,
                height: contentHeight + listPadding * 2 + extraFooter
            )
            let scrollFrame = CGRect(x: listPadding, y: listPadding + extraFooter, width: contentWidth, height: contentHeight)
            let footerFrame = showFooter ? CGRect(x: listPadding, y: listPadding, width: contentWidth, height: footerHeight) : nil
            return SwitcherPanelGeometry(
                panelSize: panelSize,
                scrollFrame: scrollFrame,
                documentSize: CGSize(width: contentWidth, height: contentHeight),
                itemFrames: [CGRect(x: 0, y: 0, width: contentWidth, height: contentHeight)],
                footerFrame: footerFrame
            )
        }

        switch displayMode {
        case .iconsAndTitles:
            var frames: [CGRect] = []
            frames.reserveCapacity(itemCount)
            for idx in 0..<itemCount {
                let y = CGFloat(idx) * (rowHeight + rowSpacing)
                frames.append(CGRect(x: 0, y: y, width: rowWidth, height: rowHeight))
            }
            let totalDocHeight = CGFloat(itemCount) * rowHeight + CGFloat(max(0, itemCount - 1)) * rowSpacing
            let visibleCount = min(itemCount, maxVisibleRows)
            let visibleHeight = CGFloat(visibleCount) * rowHeight + CGFloat(max(0, visibleCount - 1)) * rowSpacing
            let panelSize = CGSize(
                width: rowWidth + listPadding * 2,
                height: visibleHeight + listPadding * 2 + extraFooter
            )
            let scrollFrame = CGRect(x: listPadding, y: listPadding + extraFooter, width: rowWidth, height: visibleHeight)
            let footerFrame = showFooter ? CGRect(x: listPadding, y: listPadding, width: rowWidth, height: footerHeight) : nil
            return SwitcherPanelGeometry(
                panelSize: panelSize,
                scrollFrame: scrollFrame,
                documentSize: CGSize(width: rowWidth, height: totalDocHeight),
                itemFrames: frames,
                footerFrame: footerFrame
            )

        case .thumbnails:
            let availableContentWidth = max(maxCardWidth, maxPanelWidth - gridPadding * 2)
            let scale: CGFloat = options.adaptive
                ? min(1.5, max(0.65, sqrt(8 / CGFloat(itemCount)))) : 1
            let height = min(280, max(72, (CGFloat(options.previewHeight) * scale).rounded()))
            let cardHeight = Self.cardHeight - previewHeight + height
            let cardWidths = windowBounds.enumerated().map { index, bounds -> CGFloat in
                if iconOnly.contains(index) { return min(cardHeight, 120) }
                return min(availableContentWidth, max(122, (cardWidth(forWindowBounds: bounds) * height / previewHeight).rounded()))
            }

            // Pack cards left-to-right into rows up to availableContentWidth.
            struct RowBucket {
                var indices: [Int] = []
                var width: CGFloat = 0
            }

            var rows: [RowBucket] = [RowBucket()]
            for (index, width) in cardWidths.enumerated() {
                let currentCount = rows[rows.count - 1].indices.count
                let projectedWidth = currentCount == 0
                    ? width
                    : rows[rows.count - 1].width + cardSpacingX + width

                if currentCount > 0 && projectedWidth > availableContentWidth {
                    rows.append(RowBucket(indices: [index], width: width))
                } else {
                    rows[rows.count - 1].indices.append(index)
                    rows[rows.count - 1].width = projectedWidth
                }
            }

            let widestRowWidth = rows.map(\.width).max() ?? minCardWidth
            let contentWidth = max(widestRowWidth, showFooter ? 480 : widestRowWidth)

            var frames = Array(repeating: CGRect.zero, count: itemCount)
            for (rowIndex, bucket) in rows.enumerated() {
                let y = CGFloat(rowIndex) * (cardHeight + cardSpacingY)
                // Center each row horizontally inside the frosted-glass panel (matches AltTab style).
                var x = ((contentWidth - bucket.width) / 2.0).rounded()
                for itemIndex in bucket.indices {
                    let w = cardWidths[itemIndex]
                    frames[itemIndex] = CGRect(x: x, y: y, width: w, height: cardHeight)
                    x += w + cardSpacingX
                }
            }

            let totalRows = rows.count
            let totalDocHeight = CGFloat(totalRows) * cardHeight + CGFloat(max(0, totalRows - 1)) * cardSpacingY
            let usableHeight = maxPanelHeight - gridPadding * 2 - extraFooter
            let visibleRows = max(1, min(totalRows, options.rowLimit, Int(min(6, max(0, (usableHeight + cardSpacingY) / (cardHeight + cardSpacingY))))))
            let visibleHeight = CGFloat(visibleRows) * cardHeight + CGFloat(max(0, visibleRows - 1)) * cardSpacingY

            let panelSize = CGSize(
                width: contentWidth + gridPadding * 2,
                height: visibleHeight + gridPadding * 2 + extraFooter
            )
            let scrollFrame = CGRect(
                x: gridPadding,
                y: gridPadding + extraFooter,
                width: contentWidth,
                height: visibleHeight
            )
            let footerFrame = showFooter
                ? CGRect(x: gridPadding, y: gridPadding, width: contentWidth, height: footerHeight)
                : nil

            return SwitcherPanelGeometry(
                panelSize: panelSize,
                scrollFrame: scrollFrame,
                documentSize: CGSize(width: contentWidth, height: totalDocHeight),
                itemFrames: frames,
                footerFrame: footerFrame
            )
        }
    }

    /// Computes visual 2D arrow navigation using the exact laid-out item frames.
    public static func nextIndex(
        from currentIndex: Int,
        direction: NavigationDirection,
        frames: [CGRect],
        displayMode: SwitcherDisplayMode
    ) -> Int {
        let count = frames.count
        guard count > 0 else { return 0 }
        let clampedCurrent = min(max(0, currentIndex), count - 1)

        if displayMode == .iconsAndTitles {
            switch direction {
            case .up, .left:
                return (clampedCurrent - 1 + count) % count
            case .down, .right:
                return (clampedCurrent + 1) % count
            }
        }

        // Thumbnails 2D grid navigation
        switch direction {
        case .left:
            return (clampedCurrent - 1 + count) % count
        case .right:
            return (clampedCurrent + 1) % count
        case .up, .down:
            let rows = groupIndicesByRow(frames: frames)
            guard rows.count > 1 else {
                return clampedCurrent
            }
            guard let currentRowIdx = rows.firstIndex(where: { $0.contains(clampedCurrent) }) else {
                return clampedCurrent
            }

            let targetRowIdx: Int = switch direction {
            case .up:
                (currentRowIdx - 1 + rows.count) % rows.count
            case .down:
                (currentRowIdx + 1) % rows.count
            case .left, .right:
                currentRowIdx
            }

            let currentMidX = frames[clampedCurrent].midX
            let targetCandidates = rows[targetRowIdx]
            return targetCandidates.min { lhs, rhs in
                let dL = abs(frames[lhs].midX - currentMidX)
                let dR = abs(frames[rhs].midX - currentMidX)
                if dL == dR { return lhs < rhs }
                return dL < dR
            } ?? clampedCurrent
        }
    }

    private static func groupIndicesByRow(frames: [CGRect]) -> [[Int]] {
        var rows: [(y: CGFloat, indices: [Int])] = []
        for (idx, frame) in frames.enumerated() {
            if let existing = rows.firstIndex(where: { abs($0.y - frame.minY) < 4 }) {
                rows[existing].indices.append(idx)
            } else {
                rows.append((y: frame.minY, indices: [idx]))
            }
        }
        rows.sort { $0.y < $1.y }
        return rows.map(\.indices)
    }
}
