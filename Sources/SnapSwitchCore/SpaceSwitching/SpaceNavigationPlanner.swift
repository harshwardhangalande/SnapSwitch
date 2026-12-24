import Foundation

public enum SpaceNavigationPlanner {
    public static func planJump(
        displays: [DisplaySpacesDescriptor],
        targetSpaceID: SpaceID
    ) -> SpaceNavigationPlan {
        guard !displays.isEmpty else {
            return .unavailable(reason: "No managed displays found")
        }

        guard let targetDisplay = displays.first(where: { display in
            display.spaces.contains(where: { $0.id == targetSpaceID })
        }) else {
            return .unavailable(reason: "Target space \(targetSpaceID) not found on any display")
        }

        guard let targetIndex = targetDisplay.spaces.firstIndex(where: { $0.id == targetSpaceID }) else {
            return .unavailable(reason: "Target space index missing")
        }

        guard let currentIndex = targetDisplay.currentIndex else {
            return .unavailable(reason: "Current space index unknown for display \(targetDisplay.displayID)")
        }

        let delta = targetIndex - currentIndex
        if delta == 0 {
            return .stay
        }

        let direction: SpaceDirection = delta > 0 ? .right : .left
        return .step(
            direction: direction,
            count: abs(delta),
            displayID: targetDisplay.displayID,
            targetSpaceID: targetSpaceID
        )
    }

    public static func planDirectionalStep(
        display: DisplaySpacesDescriptor,
        direction: SpaceDirection
    ) -> SpaceNavigationPlan {
        guard !display.spaces.isEmpty else {
            return .unavailable(reason: "No spaces on display \(display.displayID)")
        }
        guard let currentIndex = display.currentIndex else {
            return .unavailable(reason: "Current space index unknown")
        }

        let targetIndex: Int = switch direction {
        case .left: currentIndex - 1
        case .right: currentIndex + 1
        }

        guard targetIndex >= 0 && targetIndex < display.spaces.count else {
            return .unavailable(reason: "Already at space boundary (\(direction.rawValue))")
        }

        return .step(
            direction: direction,
            count: 1,
            displayID: display.displayID,
            targetSpaceID: display.spaces[targetIndex].id
        )
    }
}
