import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit

public actor ThumbnailCache {
    private struct CacheEntry {
        let image: CGImage
        let bounds: CGRect
        let updatedAt: ContinuousClock.Instant
    }

    public struct PrefetchResult: Sendable, Equatable {
        public let capturedCount: Int
        public let hadOnScreenAttempt: Bool
        public let permissionDenied: Bool
        public let blocked: Bool

        public init(
            capturedCount: Int,
            hadOnScreenAttempt: Bool,
            permissionDenied: Bool,
            blocked: Bool
        ) {
            self.capturedCount = capturedCount
            self.hadOnScreenAttempt = hadOnScreenAttempt
            self.permissionDenied = permissionDenied
            self.blocked = blocked
        }
    }

    private var entries: [WindowID: CacheEntry] = [:]
    private var protectedIDs: Set<WindowID> = []

    func protect(_ ids: Set<WindowID>) {
        protectedIDs = ids
        for id in ids {
            entries[id] = nil
            inFlightCaptures[id]?.cancel()
        }
    }
    private var cachedShareableByID: [WindowID: SCWindow] = [:]
    private var lastShareableFetch: ContinuousClock.Instant?
    private var shareableFetchTask: Task<[WindowID: SCWindow], Error>?
    private var inFlightCaptures: [WindowID: Task<CGImage?, Never>] = [:]
    private var captureBlockedForSession = false

    private let maxEntries: Int
    private let maxAgeSeconds: TimeInterval
    private let shareableTTLSeconds: TimeInterval = 0.6

    public init(maxEntries: Int = 96, maxAgeSeconds: TimeInterval = 8.0) {
        self.maxEntries = maxEntries
        self.maxAgeSeconds = maxAgeSeconds
    }

    public func isCaptureBlocked() -> Bool {
        captureBlockedForSession
    }

    public func resetCaptureBlock() {
        captureBlockedForSession = false
    }

    public func cachedImage(for windowID: WindowID, expectedBounds: CGRect = .zero) -> CGImage? {
        guard let entry = entries[windowID] else { return nil }
        if expectedBounds != .zero && boundsChanged(entry.bounds, expectedBounds) {
            return nil
        }
        return entry.image
    }

    public func cachedCount() -> Int {
        entries.count
    }

    public func invalidate(windowID: WindowID) {
        entries.removeValue(forKey: windowID)
    }

    public func clear() {
        for task in inFlightCaptures.values { task.cancel() }
        entries.removeAll()
        cachedShareableByID.removeAll()
        lastShareableFetch = nil
        captureBlockedForSession = false
    }

    @discardableResult
    public func prefetch(windows: [WindowItem], targetWidth: Int = 460) async -> PrefetchResult {
        guard !captureBlockedForSession, CGPreflightScreenCaptureAccess(), !windows.isEmpty else {
            return PrefetchResult(
                capturedCount: 0,
                hadOnScreenAttempt: false,
                permissionDenied: captureBlockedForSession,
                blocked: captureBlockedForSession
            )
        }

        let limited = Array(windows.prefix(32))
        var hadOnScreenAttempt = false
        var freshCaptures = 0

        for item in limited {
            if Task.isCancelled || captureBlockedForSession {
                break
            }
            if let existing = entries[item.id],
               !boundsChanged(existing.bounds, item.bounds),
               ContinuousClock.now - existing.updatedAt < .seconds(maxAgeSeconds) {
                continue
            }
            if item.isOnScreen {
                hadOnScreenAttempt = true
            }
            if await thumbnail(
                for: item.id,
                expectedBounds: item.bounds,
                isOnScreen: item.isOnScreen,
                targetWidth: targetWidth
            ) != nil {
                freshCaptures += 1
            }
        }

        // Trip the circuit breaker if Screen Recording denied capture or returned nothing
        // for visible on-screen windows (e.g. toggled ON without restarting SnapSwitch).
        if !Task.isCancelled && !captureBlockedForSession && hadOnScreenAttempt && freshCaptures == 0 && entries.isEmpty {
            captureBlockedForSession = true
        }

        return PrefetchResult(
            capturedCount: freshCaptures,
            hadOnScreenAttempt: hadOnScreenAttempt,
            permissionDenied: captureBlockedForSession,
            blocked: captureBlockedForSession
        )
    }

    public func thumbnail(
        for windowID: WindowID,
        expectedBounds: CGRect = .zero,
        isOnScreen: Bool = true,
        targetWidth: Int = 460
    ) async -> CGImage? {
        guard !protectedIDs.contains(windowID) else { return nil }
        guard !captureBlockedForSession, CGPreflightScreenCaptureAccess() else {
            return entries[windowID]?.image
        }

        if let existing = entries[windowID],
           (expectedBounds == .zero || !boundsChanged(existing.bounds, expectedBounds)),
           ContinuousClock.now - existing.updatedAt < .seconds(maxAgeSeconds) {
            return existing.image
        }

        if let existingTask = inFlightCaptures[windowID] {
            return await existingTask.value
        }

        let task = Task<CGImage?, Never> {
            // Try SkyLight compositor capture first because it reads across
            // inactive/fullscreen Spaces in ~1-3 ms without requiring SCShareableContent IPC.
            if let hwImage = await captureViaCompositor(
                windowID: windowID,
                expectedBounds: expectedBounds,
                targetWidth: targetWidth
            ) {
                return hwImage
            }

            guard !captureBlockedForSession else {
                return entries[windowID]?.image
            }

            // Fallback to ScreenCaptureKit (only if not already blocked and either window is
            // on-screen or we have no cached preview yet).
            if isOnScreen || entries[windowID] == nil {
                do {
                    if let targetWindow = try await resolveSCWindow(for: windowID),
                       let scImage = await captureViaScreenCaptureKit(
                           scWindow: targetWindow,
                           windowID: windowID,
                           expectedBounds: expectedBounds,
                           targetWidth: targetWidth
                       ) {
                        return scImage
                    }
                } catch let error as NSError {
                    // SCStreamErrorUserDeclined (-3801): stop retrying to prevent continuous OS prompts.
                    if Self.isPermissionDeniedError(error) {
                        captureBlockedForSession = true
                    }
                }
            }

            // Preserve any previously captured valid preview instead of overwriting with nil.
            return entries[windowID]?.image
        }

        inFlightCaptures[windowID] = task
        let result = await task.value
        inFlightCaptures[windowID] = nil
        return result
    }

    private nonisolated static func isPermissionDeniedError(_ error: NSError) -> Bool {
        error.code == -3801
    }

    /// Captures a high-resolution preview for Peek Quick Look without overwriting the compact
    /// thumbnail cache, falling back to any cached thumbnail if live capture is unavailable.
    public func peekPreview(
        for windowID: WindowID,
        expectedBounds: CGRect = .zero,
        isOnScreen: Bool = true,
        targetWidth: Int = 1440
    ) async -> CGImage? {
        guard !captureBlockedForSession, CGPreflightScreenCaptureAccess() else {
            return entries[windowID]?.image
        }

        if let hwImage = await captureViaCompositor(
            windowID: windowID,
            expectedBounds: expectedBounds,
            targetWidth: targetWidth,
            shouldStore: false
        ) {
            return hwImage
        }

        guard !captureBlockedForSession else {
            return entries[windowID]?.image
        }

        if isOnScreen || entries[windowID] == nil {
            do {
                if let targetWindow = try await resolveSCWindow(for: windowID),
                   let scImage = await captureViaScreenCaptureKit(
                       scWindow: targetWindow,
                       windowID: windowID,
                       expectedBounds: expectedBounds,
                       targetWidth: targetWidth,
                       shouldStore: false
                   ) {
                    return scImage
                }
            } catch let error as NSError {
                if Self.isPermissionDeniedError(error) {
                    captureBlockedForSession = true
                }
            }
        }

        return entries[windowID]?.image
    }

    private func captureViaCompositor(
        windowID: WindowID,
        expectedBounds: CGRect,
        targetWidth: Int,
        shouldStore: Bool = true
    ) async -> CGImage? {
        guard let rawImage = await Task.detached(priority: .userInitiated, operation: {
            SkyLightBridge.captureWindowImage(windowID: windowID)
        }).value else {
            return nil
        }

        guard Self.hasVisiblePixels(rawImage) else {
            return nil
        }

        let trimmed = Self.cropTransparentPaddingIfNeeded(rawImage)
        guard Self.hasVisiblePixels(trimmed) else {
            return nil
        }

        let scaled = Self.downscaleIfNeeded(trimmed, maxWidth: targetWidth)
        if shouldStore {
            store(image: scaled, bounds: expectedBounds, for: windowID)
        }
        return scaled
    }

    private func captureViaScreenCaptureKit(
        scWindow: SCWindow,
        windowID: WindowID,
        expectedBounds: CGRect,
        targetWidth: Int,
        shouldStore: Bool = true
    ) async -> CGImage? {
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        let aspect = scWindow.frame.width > 0 ? scWindow.frame.height / scWindow.frame.width : 0.625
        config.width = max(160, targetWidth)
        config.height = max(100, Int(Double(config.width) * aspect))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.scalesToFit = true

        do {
            let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            guard Self.hasVisiblePixels(cgImage) else {
                return nil
            }
            let trimmed = Self.cropTransparentPaddingIfNeeded(cgImage)
            guard Self.hasVisiblePixels(trimmed) else {
                return nil
            }
            if shouldStore {
                store(image: trimmed, bounds: expectedBounds == .zero ? scWindow.frame : expectedBounds, for: windowID)
            }
            return trimmed
        } catch let error as NSError {
            if Self.isPermissionDeniedError(error) {
                captureBlockedForSession = true
            }
            return nil
        }
    }

    private func resolveSCWindow(for windowID: WindowID) async throws -> SCWindow? {
        let byID = try await fetchShareableWindows()
        return byID[windowID]
    }

    private func fetchShareableWindows() async throws -> [WindowID: SCWindow] {
        if let lastFetch = lastShareableFetch,
           ContinuousClock.now - lastFetch < .seconds(shareableTTLSeconds),
           !cachedShareableByID.isEmpty {
            return cachedShareableByID
        }

        if let inFlight = shareableFetchTask {
            return try await inFlight.value
        }

        let task = Task<[WindowID: SCWindow], Error> {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            var byID: [WindowID: SCWindow] = [:]
            byID.reserveCapacity(content.windows.count)
            for window in content.windows {
                byID[window.windowID] = window
            }
            return byID
        }
        shareableFetchTask = task
        do {
            let byID = try await task.value
            shareableFetchTask = nil
            cachedShareableByID = byID
            lastShareableFetch = ContinuousClock.now
            return byID
        } catch {
            shareableFetchTask = nil
            throw error
        }
    }

    private func store(image: CGImage, bounds: CGRect, for windowID: WindowID) {
        guard !Task.isCancelled, !protectedIDs.contains(windowID) else { return }
        entries[windowID] = CacheEntry(image: image, bounds: bounds, updatedAt: ContinuousClock.now)
        if entries.count > maxEntries {
            let sorted = entries.sorted { $0.value.updatedAt < $1.value.updatedAt }
            for (oldestID, _) in sorted.prefix(entries.count - maxEntries) {
                entries.removeValue(forKey: oldestID)
            }
        }
    }

    private func boundsChanged(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.width - b.width) > 12 || abs(a.height - b.height) > 12
    }

    /// Rejects completely empty/transparent frames returned for unmapped surfaces so fallback paths can run.
    public nonisolated static func hasVisiblePixels(_ image: CGImage) -> Bool {
        guard image.width >= 2, image.height >= 2 else {
            return false
        }
        let sampleW = min(64, image.width)
        let sampleH = min(48, image.height)
        var pixels = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return true
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        for index in stride(from: 3, to: pixels.count, by: 4) {
            if pixels[index] > 8 {
                return true
            }
        }
        return false
    }

    /// Trims large transparent padding margins (e.g. a 1x or smaller sub-surface drawn
    /// into a corner of a larger fullscreen backing buffer) so previews fill their cards.
    public nonisolated static func cropTransparentPaddingIfNeeded(_ image: CGImage) -> CGImage {
        let imgWidth = image.width
        let imgHeight = image.height
        guard imgWidth >= 32, imgHeight >= 32 else {
            return image
        }

        let sampleW = min(160, imgWidth)
        let sampleH = min(120, imgHeight)
        var pixels = [UInt8](repeating: 0, count: sampleW * sampleH * 4)

        guard let ctx = CGContext(
            data: &pixels,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return image
        }

        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        var minX = sampleW
        var minY = sampleH
        var maxX = -1
        var maxY = -1

        for y in 0..<sampleH {
            let rowOffset = y * sampleW * 4
            for x in 0..<sampleW {
                let alpha = pixels[rowOffset + x * 4 + 3]
                if alpha > 20 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        guard maxX >= minX, maxY >= minY else {
            return image
        }

        let spanW = maxX - minX + 1
        let spanH = maxY - minY + 1
        let widthRatio = Double(spanW) / Double(sampleW)
        let heightRatio = Double(spanH) / Double(sampleH)

        // Only crop when there is significant transparent padding (>= 12% on width or height).
        guard widthRatio < 0.88 || heightRatio < 0.88 else {
            return image
        }
        // Ignore tiny 1-2px artifacts.
        guard widthRatio > 0.12 && heightRatio > 0.12 else {
            return image
        }

        let scaleX = Double(imgWidth) / Double(sampleW)
        let scaleY = Double(imgHeight) / Double(sampleH)
        let cropRect = CGRect(
            x: max(0, Int((Double(minX) * scaleX).rounded(.down))),
            y: max(0, Int((Double(minY) * scaleY).rounded(.down))),
            width: min(imgWidth, Int((Double(spanW) * scaleX).rounded(.up))),
            height: min(imgHeight, Int((Double(spanH) * scaleY).rounded(.up)))
        ).intersection(CGRect(x: 0, y: 0, width: imgWidth, height: imgHeight))

        guard cropRect.width >= 24, cropRect.height >= 24 else {
            return image
        }
        return image.cropping(to: cropRect) ?? image
    }

    private nonisolated static func downscaleIfNeeded(_ image: CGImage, maxWidth: Int) -> CGImage {
        let width = image.width
        let height = image.height
        guard width > maxWidth, width > 0, height > 0 else {
            return image
        }

        let scale = Double(maxWidth) / Double(width)
        let targetWidth = max(1, maxWidth)
        let targetHeight = max(1, Int((Double(height) * scale).rounded()))
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return image
        }

        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return ctx.makeImage() ?? image
    }
}
