import CoreGraphics
import Foundation
import Testing
@testable import SnapSwitchCore

@Suite("WindowFilter")
struct WindowFilterTests {
    private func candidate(
        id: WindowID,
        pid: pid_t = 200,
        owner: String = "Brave Browser",
        title: String = "GitHub",
        layer: Int = 0,
        bounds: CGRect = CGRect(x: 0, y: 0, width: 1200, height: 800),
        isRegularApp: Bool = true,
        isHiddenApp: Bool = false,
        isMinimized: Bool = false,
        spaceIDs: [SpaceID] = [43]
    ) -> RawWindowCandidate {
        RawWindowCandidate(
            id: id,
            pid: pid,
            ownerName: owner,
            bundleIdentifier: "com.example.\(owner)",
            title: title,
            layer: layer,
            bounds: bounds,
            isOnScreen: true,
            isRegularApp: isRegularApp,
            isHiddenApp: isHiddenApp,
            isMinimized: isMinimized,
            spaceIDs: spaceIDs
        )
    }

    @Test("Filters background/accessory apps, self PID, tiny helpers, and phantom empty Electron surfaces")
    func filtersNoiseAndDeduplicatesHelpers() {
        let candidates = [
            candidate(id: 1, pid: 999, owner: "SnapSwitch", title: "SnapSwitch Settings"), // own Settings window IS included
            candidate(id: 100, pid: 999, owner: "SnapSwitch", title: ""), // untitled self overlay is excluded
            candidate(id: 2, pid: 802, owner: "CursorUIViewService", title: "", isRegularApp: false),
            candidate(id: 3, pid: 417, owner: "Window Server", title: "", isRegularApp: true),
            candidate(id: 4, pid: 300, owner: "Stats", title: "RAM", bounds: CGRect(x: 0, y: 0, width: 40, height: 22), isRegularApp: true),
            candidate(id: 5, pid: 674, owner: "Brave Browser", title: "", spaceIDs: [43]), // blank helper on same space as wid 6
            candidate(id: 6, pid: 674, owner: "Brave Browser", title: "Iris Repo", spaceIDs: [43]),
            candidate(id: 7, pid: 674, owner: "Brave Browser", title: "", spaceIDs: []) // unattached non-hidden helper
        ]

        let result = WindowFilter.filter(
            candidates: candidates,
            config: .default,
            excludedPID: 999,
            excludedWindowIDs: [100],
            activeSpaceID: 43,
            activeDisplaySpaceIDs: [4, 43]
        )

        #expect(result.map(\.id) == [1, 6])
    }

    @Test("Respects currentSpace scope and keeps hidden/minimized apps when enabled")
    func scopesAndHiddenMinimized() {
        let candidates = [
            candidate(id: 10, pid: 10, owner: "Notes", title: "Draft", spaceIDs: [4]),
            candidate(id: 11, pid: 11, owner: "Safari", title: "Docs", spaceIDs: [22]),
            candidate(id: 12, pid: 12, owner: "ChatGPT", title: "Chat", isHiddenApp: true, spaceIDs: [])
        ]

        var currentOnly = SwitcherConfig.default
        currentOnly.spaceScope = .currentSpace
        let scoped = WindowFilter.filter(
            candidates: candidates,
            config: currentOnly,
            excludedPID: 999,
            activeSpaceID: 22,
            activeDisplaySpaceIDs: [4, 22]
        )
        #expect(scoped.map(\.id) == [11])

        let all = WindowFilter.filter(
            candidates: candidates,
            config: .default,
            excludedPID: 999,
            activeSpaceID: 22,
            activeDisplaySpaceIDs: [4, 22]
        )
        #expect(all.map(\.id) == [10, 11, 12])
    }

    @Test("Drops fullscreen toolbar strips, picks largest blank-title window, and keeps AX standard windows")
    func filtersToolbarStripsAndPicksLargestUntitled() {
        let candidates = [
            candidate(id: 1, pid: 500, owner: "Gemini", title: "", bounds: CGRect(x: 0, y: 0, width: 1440, height: 52), spaceIDs: [16]),
            candidate(id: 2, pid: 500, owner: "Gemini", title: "", bounds: CGRect(x: 0, y: 0, width: 500, height: 500), spaceIDs: [16]),
            candidate(id: 3, pid: 500, owner: "Gemini", title: "", bounds: CGRect(x: 0, y: 0, width: 1440, height: 900), spaceIDs: [16]),
            RawWindowCandidate(
                id: 4,
                pid: 501,
                ownerName: "Notes",
                bundleIdentifier: "com.apple.Notes",
                title: "",
                layer: 0,
                bounds: CGRect(x: 0, y: 0, width: 900, height: 700),
                isOnScreen: false,
                isRegularApp: true,
                hasAXStandardSubrole: true,
                spaceIDs: []
            )
        ]

        let result = WindowFilter.filter(
            candidates: candidates,
            config: .default,
            excludedPID: 999,
            activeSpaceID: 4,
            activeDisplaySpaceIDs: [4, 16]
        )

        #expect(result.map(\.id) == [3, 4])
    }

    @Test("Allows self Settings window while excluding the switcher overlay panel itself")
    func allowsOwnSettingsWindow() {
        let candidates = [
            RawWindowCandidate(
                id: 243,
                pid: 999,
                ownerName: "SnapSwitch",
                bundleIdentifier: "com.snapswitch.app",
                title: "SnapSwitch Settings",
                layer: 0,
                bounds: CGRect(x: 0, y: 0, width: 504, height: 597),
                isOnScreen: true,
                isRegularApp: false,
                spaceIDs: [4]
            ),
            RawWindowCandidate(
                id: 246,
                pid: 999,
                ownerName: "SnapSwitch",
                bundleIdentifier: "com.snapswitch.app",
                title: "",
                layer: 0,
                bounds: CGRect(x: 0, y: 0, width: 1163, height: 202),
                isOnScreen: true,
                isRegularApp: false,
                spaceIDs: [4]
            )
        ]

        let result = WindowFilter.filter(
            candidates: candidates,
            config: .default,
            excludedPID: 999,
            excludedWindowIDs: [246],
            activeSpaceID: 4,
            activeDisplaySpaceIDs: [4]
        )

        #expect(result.map(\.id) == [243])

        var currentSpaceOnly = SwitcherConfig.default
        currentSpaceOnly.spaceScope = .currentSpace
        let emptySpaceOwnWindow = [
            RawWindowCandidate(
                id: 243,
                pid: 999,
                ownerName: "SnapSwitch",
                bundleIdentifier: "com.snapswitch.app",
                title: "SnapSwitch Settings",
                layer: 0,
                bounds: CGRect(x: 0, y: 0, width: 504, height: 597),
                isOnScreen: true,
                isRegularApp: false,
                spaceIDs: []
            )
        ]
        let scopedResult = WindowFilter.filter(
            candidates: emptySpaceOwnWindow,
            config: currentSpaceOnly,
            excludedPID: 999,
            excludedWindowIDs: [246],
            activeSpaceID: 4,
            activeDisplaySpaceIDs: [4]
        )
        #expect(scopedResult.map(\.id) == [243])
    }

    @Test("Crops transparent padding when window content only occupies a corner of a larger buffer")
    func cropsTransparentPadding() throws {
        let width = 200
        let height = 200
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        // Paint opaque content only in bottom-left 100x100 quadrant (in CGImage row coordinates, y = 100..<200).
        for y in 100..<200 {
            for x in 0..<100 {
                let idx = (y * width + x) * 4
                pixels[idx] = 255
                pixels[idx + 1] = 255
                pixels[idx + 2] = 255
                pixels[idx + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let img = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            Issue.record("Failed to construct test CGImage")
            return
        }

        let cropped = ThumbnailCache.cropTransparentPaddingIfNeeded(img)
        #expect(cropped.width <= 105)
        #expect(cropped.height <= 105)

        var verifyPixel = [UInt8](repeating: 0, count: 4)
        guard let verifyCtx = CGContext(
            data: &verifyPixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            Issue.record("Failed to construct verification CGContext")
            return
        }
        verifyCtx.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(verifyPixel[3] > 200)
        #expect(verifyPixel[0] > 200)
    }

    @Test("Safely rejects out-of-range 64-bit AppKit windowNumber sentinels without trapping")
    func rejectsOutOfRangeWindowNumberSentinels() {
        #expect(WindowEnumerator.validWindowID(fromWindowNumber: -1) == nil)
        #expect(WindowEnumerator.validWindowID(fromWindowNumber: 0) == nil)
        #expect(WindowEnumerator.validWindowID(fromWindowNumber: 4_294_967_296) == nil)
        #expect(WindowEnumerator.validWindowID(fromWindowNumber: 243) == 243)
    }

    @Test("Detects whether captured CGImages contain any visible pixels")
    func detectsVisiblePixelsVersusEmptyTransparentBuffer() {
        let width = 40
        let height = 40
        let transparentBytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let emptyProvider = CGDataProvider(data: Data(transparentBytes) as CFData),
              let emptyImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: emptyProvider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            Issue.record("Failed to construct empty test CGImage")
            return
        }
        #expect(!ThumbnailCache.hasVisiblePixels(emptyImage))

        var visibleBytes = transparentBytes
        visibleBytes[(10 * width + 10) * 4 + 0] = 200
        visibleBytes[(10 * width + 10) * 4 + 3] = 255
        guard let visibleProvider = CGDataProvider(data: Data(visibleBytes) as CFData),
              let visibleImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: visibleProvider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            Issue.record("Failed to construct visible test CGImage")
            return
        }
        #expect(ThumbnailCache.hasVisiblePixels(visibleImage))
    }

    @Test("ThumbnailCache capture block resets cleanly")
    func thumbnailCacheCaptureBlockResetsCleanly() async {
        let cache = ThumbnailCache()
        #expect(await cache.isCaptureBlocked() == false)
        await cache.resetCaptureBlock()
        #expect(await cache.isCaptureBlocked() == false)
    }
}
