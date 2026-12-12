import ARKit

/// Derives the contract `TrackingState` from ARKit's camera tracking state and
/// whether the session's world frame is the active room map's frame.
struct TrackingStateMachine {
    private enum MapState: Equatable {
        case none
        /// Running with `initialWorldMap`. Frames still in flight from before the
        /// reset can report `.normal`, so a match only counts after ARKit has
        /// reported a non-normal state for the new run.
        case awaitingMatch(sawReset: Bool)
        case matched
    }

    private var map = MapState.none

    /// The session was run with a saved map as `initialWorldMap`.
    mutating func loadMap() {
        map = .awaitingMatch(sawReset: false)
    }

    /// The current world frame becomes the map's frame, because the map was
    /// just saved from this session.
    mutating func adoptCurrentFrame() {
        map = .matched
    }

    mutating func unloadMap() {
        map = .none
    }

    mutating func update(_ camera: ARCamera.TrackingState) -> TrackingState {
        switch (map, camera) {
        case (.none, _):
            return .noMap
        case (.awaitingMatch(sawReset: false), .normal):
            return .relocalizing
        case (.awaitingMatch, .normal):
            map = .matched
            return .tracking
        case (.awaitingMatch, _):
            map = .awaitingMatch(sawReset: true)
            return .relocalizing
        case (.matched, .normal):
            return .tracking
        case (.matched, .limited(.relocalizing)):
            return .relocalizing
        case (.matched, _):
            return .limited
        }
    }

    static func issue(_ camera: ARCamera.TrackingState) -> TrackingIssue? {
        switch camera {
        case .normal, .limited(.relocalizing): nil
        case .notAvailable, .limited(.initializing): .initializing
        case .limited(.excessiveMotion): .excessiveMotion
        case .limited(.insufficientFeatures): .insufficientFeatures
        @unknown default: nil
        }
    }
}
