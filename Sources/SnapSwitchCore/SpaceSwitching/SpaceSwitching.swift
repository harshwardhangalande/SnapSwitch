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
        settleTimeoutMs: Int = 180,
        displayID: String? = nil
    ) async throws -> SpaceJumpResult {
        try await execute(
            direction: direction, steps: steps, targetSpaceID: targetSpaceID,
            backend: backend, settleTimeoutMs: settleTimeoutMs
        ) {
            guard let displayID else { return SkyLightBridge.globalActiveSpaceID() }
            return SkyLightBridge.managedDisplaySpaces()
                .first(where: { $0.displayID == displayID })?.currentSpaceID
        }
    }

    static func execute(
        direction: SpaceDirection, steps: Int, targetSpaceID: SpaceID?,
        backend: any SpaceSwitching, settleTimeoutMs: Int,
        currentSpace: @Sendable () -> SpaceID?
    ) async throws -> SpaceJumpResult {
        let start = ContinuousClock.now
        let before = currentSpace()
        var posted = 0
        var current = before
        func result(settled: Bool) -> SpaceJumpResult {
            SpaceJumpResult(
                backendID: backend.backendID, stepsPosted: posted, settled: settled,
                beforeSpaceID: before, afterSpaceID: current, elapsedMilliseconds: durationMs(from: start)
            )
        }
        guard steps > 0, !(backend is StandardActivationBackend), before != nil else {
            return result(settled: false)
        }
        if let targetSpaceID, before == targetSpaceID { return result(settled: true) }

        for step in 0..<steps {
            // Pace only between events. Never post another swipe after a newer switch took over.
            if step > 0 { try await Task.sleep(for: .milliseconds(8)) }
            try Task.checkCancellation()
            try backend.move(direction: direction)
            posted += 1
        }

        let deadline = ContinuousClock.now + .milliseconds(settleTimeoutMs)
        while true {
            try Task.checkCancellation()
            current = currentSpace()
            if let current, targetSpaceID.map({ $0 == current }) ?? (current != before) {
                return result(settled: true)
            }
            guard ContinuousClock.now < deadline else { return result(settled: false) }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private static func durationMs(from start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        let comps = elapsed.components
        return Double(comps.seconds) * 1000.0 + Double(comps.attoseconds) / 1_000_000_000_000_000.0
    }
}
