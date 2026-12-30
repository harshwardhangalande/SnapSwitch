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
    private var owners: [WindowID: pid_t] = [:]
    private var bytes = 0
    private var consecutiveEmptyBatches = 0

    // CGWindowIDs can be recycled. Discard stale images, including in-flight work,
    // before a later process can inherit the previous owner's preview.
    func reconcile(_ windows: [WindowItem], protected: Set<WindowID>) {
        var next: [WindowID: pid_t] = [:]
        for item in windows { next[item.id] = item.pid }
        for (id, pid) in owners where next[id] != pid { invalidate(windowID: id) }
        owners = next
        protect(protected)
    }

    func cachedBytes() -> Int { bytes }

    func protect(_ ids: Set<WindowID>) {
        protectedIDs = ids
        for id in ids {
            invalidate(windowID: id)
        }
    }
    private var cachedShareableByID: [WindowID: SCWindow] = [:]
    private var lastShareableFetch: ContinuousClock.Instant?
    private var shareableFetchTask: Task<[WindowID: SCWindow], Error>?
    private var inFlightCaptures: [WindowID: Task<CGImage?, Never>] = [:]
    private var captureBlockedForSession = false

    private let maxBytes: Int
    private let maxEntries: Int
    private let maxAgeSeconds: TimeInterval
    private let shareableTTLSeconds: TimeInterval = 0.6

    public init(maxEntries: Int = 96, maxAgeSeconds: TimeInterval = 8.0, maxBytes: Int = 24 * 1024 * 1024) {
        self.maxBytes = max(0, maxBytes)
        self.maxEntries = max(0, maxEntries)
        self.maxAgeSeconds = max(0, maxAgeSeconds)
    }

    public func isCaptureBlocked() -> Bool {
        captureBlockedForSession
    }

    public func resetCaptureBlock() {
        consecutiveEmptyBatches = 0
        captureBlockedForSession = false
    }

    public func cachedImage(for windowID: WindowID, expectedBounds: CGRect = .zero, owner: pid_t? = nil) -> CGImage? {
        guard !protectedIDs.contains(windowID), owner == nil || owners[windowID] == owner,
              let entry = entries[windowID], ContinuousClock.now - entry.updatedAt < .seconds(maxAgeSeconds)
        else { return nil }
        if expectedBounds != .zero && boundsChanged(entry.bounds, expectedBounds) {
            return nil
        }
        return entry.image
    }

    public func cachedCount() -> Int {
        entries.count
    }

    public func invalidate(windowID: WindowID) {
        inFlightCaptures.removeValue(forKey: windowID)?.cancel()
        cachedShareableByID[windowID] = nil
        evict(windowID)
    }

    public func clear() {
        for task in inFlightCaptures.values { task.cancel() }
        inFlightCaptures.removeAll()
        shareableFetchTask?.cancel()
        shareableFetchTask = nil
        bytes = 0
        entries.removeAll()
        owners.removeAll()
        consecutiveEmptyBatches = 0
        cachedShareableByID.removeAll()
        lastShareableFetch = nil
        // Evicting previews under memory pressure must not retry a denied capture.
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

        // Warm only the leading MRU cards. The visible panel fetches the rest in priority order.
        let limited = windows.prefix(8)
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
                for: item.id, owner: item.pid,
                expectedBounds: item.bounds,
                isOnScreen: item.isOnScreen,
                targetWidth: targetWidth
            ) != nil {
                freshCaptures += 1
            }
        }

        if !Task.isCancelled {
            recordBatch(onScreen: hadOnScreenAttempt, captured: freshCaptures)
        }
        return PrefetchResult(
            capturedCount: freshCaptures,
            hadOnScreenAttempt: hadOnScreenAttempt,
            permissionDenied: captureBlockedForSession,
            blocked: captureBlockedForSession
        )
    }

    func recordBatch(onScreen: Bool, captured: Int) {
        if captured > 0 { consecutiveEmptyBatches = 0 }
        else if onScreen && entries.isEmpty {
            // A single transient empty frame during a Space transition isn't a denial.
            consecutiveEmptyBatches += 1
            if consecutiveEmptyBatches >= 3 { captureBlockedForSession = true }
        }
    }

    public func thumbnail(
        for windowID: WindowID, owner: pid_t? = nil,
        expectedBounds: CGRect = .zero,
        isOnScreen: Bool = true,
        targetWidth: Int = 460
    ) async -> CGImage? {
        guard !Task.isCancelled, !protectedIDs.contains(windowID) else { return nil }
        if let owner {
            if let old = owners[windowID], old != owner { return nil }
            owners[windowID] = owner
        }
        guard !captureBlockedForSession, CGPreflightScreenCaptureAccess() else { return nil }

        if let existing = entries[windowID],
           (expectedBounds == .zero || !boundsChanged(existing.bounds, expectedBounds)),
           ContinuousClock.now - existing.updatedAt < .seconds(maxAgeSeconds) {
            return existing.image
        }

        if let existingTask = inFlightCaptures[windowID] {
            let image = await existingTask.value
            guard !Task.isCancelled, !existingTask.isCancelled, !protectedIDs.contains(windowID) else { return nil }
            return image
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

            guard !Task.isCancelled, !captureBlockedForSession else {
                return cachedImage(for: windowID, expectedBounds: expectedBounds)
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
                    if !Task.isCancelled && Self.isPermissionDeniedError(error) {
                        captureBlockedForSession = true
                    }
                }
            }

            // Preserve any previously captured valid preview instead of overwriting with nil.
            return cachedImage(for: windowID, expectedBounds: expectedBounds)
        }

        inFlightCaptures[windowID] = task
        let result = await task.value
        if inFlightCaptures[windowID] == task { inFlightCaptures[windowID] = nil }
        guard !task.isCancelled, !Task.isCancelled, !protectedIDs.contains(windowID) else { return nil }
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
        guard !Task.isCancelled, !captureBlockedForSession, CGPreflightScreenCaptureAccess() else { return nil }

        if let hwImage = await captureViaCompositor(
            windowID: windowID,
            expectedBounds: expectedBounds,
            targetWidth: targetWidth,
            shouldStore: false
        ) {
            return hwImage
        }

        guard !Task.isCancelled, !captureBlockedForSession else {
            return cachedImage(for: windowID, expectedBounds: expectedBounds)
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
                if !Task.isCancelled && Self.isPermissionDeniedError(error) {
                    captureBlockedForSession = true
                }
            }
        }

        return cachedImage(for: windowID, expectedBounds: expectedBounds)
    }

    private func captureViaCompositor(
        windowID: WindowID,
        expectedBounds: CGRect,
        targetWidth: Int,
        shouldStore: Bool = true
    ) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        // Keep capture and bitmap processing off the actor so cache hits never wait on scaling.
        let job = Task.detached(priority: Task.currentPriority) { () -> CGImage? in
            guard !Task.isCancelled, let raw = SkyLightBridge.captureWindowImage(windowID: windowID),
                  !Task.isCancelled, Self.hasVisiblePixels(raw) else { return nil }
            let trimmed = Self.cropTransparentPaddingIfNeeded(raw)
            guard !Task.isCancelled, trimmed === raw || Self.hasVisiblePixels(trimmed) else { return nil }
            return Self.downscaleIfNeeded(trimmed, maxWidth: targetWidth)
        }
        let result = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
        guard !Task.isCancelled, let scaled = result else { return nil }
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
        guard !Task.isCancelled else { return nil }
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
            guard !Task.isCancelled, Self.hasVisiblePixels(cgImage) else {
                return nil
            }
            let trimmed = Self.cropTransparentPaddingIfNeeded(cgImage)
            guard trimmed === cgImage || Self.hasVisiblePixels(trimmed) else {
                return nil
            }
            if shouldStore {
                store(image: trimmed, bounds: expectedBounds == .zero ? scWindow.frame : expectedBounds, for: windowID)
            }
            return trimmed
        } catch let error as NSError {
            if !Task.isCancelled && Self.isPermissionDeniedError(error) {
                captureBlockedForSession = true
            }
            return nil
        }
    }

    private func resolveSCWindow(for windowID: WindowID) async throws -> SCWindow? {
        let byID = try await fetchShareableWindows()
        guard !Task.isCancelled, let target = byID[windowID] else { return nil }
        if let owner = owners[windowID], target.owningApplication?.processID != owner { return nil }
        return target
    }

    private func fetchShareableWindows() async throws -> [WindowID: SCWindow] {
        if let lastFetch = lastShareableFetch,
           ContinuousClock.now - lastFetch < .seconds(shareableTTLSeconds),
           !cachedShareableByID.isEmpty {
            return cachedShareableByID
        }

        if let inFlight = shareableFetchTask {
            let result = try await inFlight.value
            guard !inFlight.isCancelled else { throw CancellationError() }
            return result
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
            guard !task.isCancelled, shareableFetchTask == task else { throw CancellationError() }
            shareableFetchTask = nil
            cachedShareableByID = byID
            lastShareableFetch = ContinuousClock.now
            return byID
        } catch {
            if shareableFetchTask == task { shareableFetchTask = nil }
            throw error
        }
    }

    private func evict(_ id: WindowID) {
        if let removed = entries.removeValue(forKey: id) {
            bytes -= removed.image.bytesPerRow * removed.image.height
        }
    }

    func store(image: CGImage, bounds: CGRect, for windowID: WindowID) {
        guard !Task.isCancelled, !protectedIDs.contains(windowID), maxEntries > 0 else { return }
        let cost = image.bytesPerRow * image.height
        evict(windowID)
        guard cost <= maxBytes else { return }
        while entries.count >= maxEntries || bytes > maxBytes - cost {
            guard let oldest = entries.min(by: { $0.value.updatedAt < $1.value.updatedAt }) else { break }
            evict(oldest.key)
        }
        entries[windowID] = CacheEntry(image: image, bounds: bounds, updatedAt: .now)
        bytes += cost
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
