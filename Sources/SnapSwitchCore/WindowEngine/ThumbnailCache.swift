import CoreGraphics
import Foundation
import ScreenCaptureKit

public actor ThumbnailCache {
    private struct CacheEntry {
        let image: CGImage
        let updatedAt: ContinuousClock.Instant
    }

    private var entries: [WindowID: CacheEntry] = [:]
    private var cachedShareableByID: [WindowID: SCWindow] = [:]
    private var lastShareableFetch: ContinuousClock.Instant?

    private let maxEntries: Int
    private let maxAgeSeconds: TimeInterval
    private let shareableTTLSeconds: TimeInterval = 0.45

    public init(maxEntries: Int = 24, maxAgeSeconds: TimeInterval = 3.0) {
        self.maxEntries = maxEntries
        self.maxAgeSeconds = maxAgeSeconds
    }

    public func cachedImage(for windowID: WindowID) -> CGImage? {
        entries[windowID]?.image
    }

    public func invalidate(windowID: WindowID) {
        entries.removeValue(forKey: windowID)
    }

    public func clear() {
        entries.removeAll()
        cachedShareableByID.removeAll()
        lastShareableFetch = nil
    }

    public func thumbnail(for windowID: WindowID, targetWidth: Int = 360) async -> CGImage? {
        guard CGPreflightScreenCaptureAccess() else {
            return nil
        }

        if let existing = entries[windowID],
           ContinuousClock.now - existing.updatedAt < .seconds(maxAgeSeconds) {
            return existing.image
        }

        do {
            guard let targetWindow = try await resolveSCWindow(for: windowID) else {
                return entries[windowID]?.image
            }

            let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
            let config = SCStreamConfiguration()
            let aspect = targetWindow.frame.width > 0 ? targetWindow.frame.height / targetWindow.frame.width : 0.625
            config.width = max(120, targetWidth)
            config.height = max(80, Int(Double(config.width) * aspect))
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.showsCursor = false
            config.scalesToFit = true

            let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            store(image: cgImage, for: windowID)
            return cgImage
        } catch {
            return entries[windowID]?.image
        }
    }

    private func resolveSCWindow(for windowID: WindowID) async throws -> SCWindow? {
        if let lastFetch = lastShareableFetch,
           ContinuousClock.now - lastFetch < .seconds(shareableTTLSeconds),
           let cached = cachedShareableByID[windowID] {
            return cached
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        var byID: [WindowID: SCWindow] = [:]
        byID.reserveCapacity(content.windows.count)
        for window in content.windows {
            byID[window.windowID] = window
        }
        cachedShareableByID = byID
        lastShareableFetch = ContinuousClock.now
        return byID[windowID]
    }

    private func store(image: CGImage, for windowID: WindowID) {
        entries[windowID] = CacheEntry(image: image, updatedAt: ContinuousClock.now)
        if entries.count > maxEntries {
            let sorted = entries.sorted { $0.value.updatedAt < $1.value.updatedAt }
            for (oldestID, _) in sorted.prefix(entries.count - maxEntries) {
                entries.removeValue(forKey: oldestID)
            }
        }
    }
}
