import CSnapSwitchPrivate
import Foundation

public enum SpaceBackendMode: String, Sendable, Codable, CaseIterable {
    case auto
    case modernMacOS27
    case legacyDockSwipe
    case standardFallback
}

public enum SpaceSwitchError: Error, Sendable, Equatable {
    case unsupportedBackend(String)
    case eventPostFailed(String)
    case spaceDidNotChange(expected: SpaceID?, actual: SpaceID?)
}

public protocol SpaceSwitching: Sendable {
    var backendID: String { get }
    var isSupportedOnCurrentOS: Bool { get }
    func move(direction: SpaceDirection) throws
}

public struct ModernDockSwipeBackend: SpaceSwitching {
    public let backendID = "modern-macos27-iohid"

    public init() {}

    public var isSupportedOnCurrentOS: Bool {
        ss_requires_modern_dock_swipe()
    }

    public func move(direction: SpaceDirection) throws {
        let natural = ss_natural_scrolling_enabled()
        let ok = ss_post_modern_dock_swipe(direction.integerDirection, natural)
        if !ok {
            throw SpaceSwitchError.eventPostFailed("Failed to post macOS 27 augmented dock-swipe event")
        }
    }
}

public struct LegacyDockSwipeBackend: SpaceSwitching {
    public let backendID = "legacy-dock-swipe"
    private let velocity: Double

    public init(velocity: Double = 400.0) {
        self.velocity = velocity
    }

    public var isSupportedOnCurrentOS: Bool {
        !ss_requires_modern_dock_swipe()
    }

    public func move(direction: SpaceDirection) throws {
        let ok = ss_post_legacy_dock_swipe(direction.integerDirection, velocity)
        if !ok {
            throw SpaceSwitchError.eventPostFailed("Failed to post legacy dock-swipe event")
        }
    }
}

public struct StandardActivationBackend: SpaceSwitching {
    public let backendID = "standard-macos-fallback"
    public let isSupportedOnCurrentOS = true

    public init() {}

    public func move(direction: SpaceDirection) throws {
        // Intentional no-op: relies on standard app/window activation (plays native macOS animation).
    }
}

public enum SpaceSwitcherFactory {
    public static func makeBackend(mode: SpaceBackendMode = .auto) -> any SpaceSwitching {
        switch mode {
        case .auto:
            let modern = ModernDockSwipeBackend()
            if modern.isSupportedOnCurrentOS {
                return modern
            }
            return LegacyDockSwipeBackend()
        case .modernMacOS27:
            return ModernDockSwipeBackend()
        case .legacyDockSwipe:
            return LegacyDockSwipeBackend()
        case .standardFallback:
            return StandardActivationBackend()
        }
    }
}

public struct SpaceJumpResult: Sendable, Equatable {
    public let backendID: String
    public let stepsPosted: Int
    public let settled: Bool
    public let beforeSpaceID: SpaceID?
    public let afterSpaceID: SpaceID?
    public let elapsedMilliseconds: Double
}

public enum SpaceJumpExecutor {
    /// Posts `count` instant swipe steps and bounds-waits briefly for the target Space to settle.
    public static func jump(
        direction: SpaceDirection,
        steps: Int,
        targetSpaceID: SpaceID?,
        backend: any SpaceSwitching,
        settleTimeoutMs: Int = 180
    ) async throws -> SpaceJumpResult {
        let start = ContinuousClock.now
        let beforeSpace = SkyLightBridge.globalActiveSpaceID()

        if backend is StandardActivationBackend {
            let elapsed = durationMs(from: start)
            return SpaceJumpResult(
                backendID: backend.backendID,
                stepsPosted: 0,
                settled: false,
                beforeSpaceID: beforeSpace,
                afterSpaceID: beforeSpace,
                elapsedMilliseconds: elapsed
            )
        }

        for _ in 0..<steps {
            try backend.move(direction: direction)
            if steps > 1 {
                // Tiny pacing gap prevents Dock from coalescing or wedging multi-hop bursts.
                try? await Task.sleep(for: .milliseconds(8))
            }
        }

        var currentSpace = SkyLightBridge.globalActiveSpaceID()
        if let expected = targetSpaceID {
            let deadline = ContinuousClock.now + .milliseconds(settleTimeoutMs)
            while ContinuousClock.now < deadline {
                if currentSpace == expected {
                    break
                }
                try? await Task.sleep(for: .milliseconds(2))
                currentSpace = SkyLightBridge.globalActiveSpaceID()
            }
            return SpaceJumpResult(
                backendID: backend.backendID,
                stepsPosted: steps,
                settled: currentSpace == expected,
                beforeSpaceID: beforeSpace,
                afterSpaceID: currentSpace,
                elapsedMilliseconds: durationMs(from: start)
            )
        } else {
            let deadline = ContinuousClock.now + .milliseconds(settleTimeoutMs)
            while ContinuousClock.now < deadline {
                if currentSpace != nil && currentSpace != beforeSpace {
                    break
                }
                try? await Task.sleep(for: .milliseconds(2))
                currentSpace = SkyLightBridge.globalActiveSpaceID()
            }
            return SpaceJumpResult(
                backendID: backend.backendID,
                stepsPosted: steps,
                settled: currentSpace != beforeSpace,
                beforeSpaceID: beforeSpace,
                afterSpaceID: currentSpace,
                elapsedMilliseconds: durationMs(from: start)
            )
        }
    }

    private static func durationMs(from start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        let comps = elapsed.components
        return Double(comps.seconds) * 1000.0 + Double(comps.attoseconds) / 1_000_000_000_000_000.0
    }
}
