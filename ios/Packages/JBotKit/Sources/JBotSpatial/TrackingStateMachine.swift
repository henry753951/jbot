import ARKit

/// Derives the contract `TrackingState` from ARKit's camera tracking state and
/// whether the session's world frame is the active room map's frame.
struct TrackingStateMachine {
    private enum MapState: Equatable {
        case none
        case awaitingMatch(Search)
        case matched
    }

    /// Progress of a run with `initialWorldMap`; decides whether `.normal` is a match.
    private enum Search {
        /// Frames still in flight from before the reset can report `.normal`.
        case started
        case running
        case relocalizing
        /// ARKit initialized again after it had begun to relocalize: it dropped
        /// the map and tracks in a fresh world frame.
        case lostMap
    }

    private var map = MapState.none

    /// The session was run with a saved map as `initialWorldMap`.
    mutating func loadMap() {
        map = .awaitingMatch(.started)
    }

    /// The current world frame becomes the map's frame, because the map was
    /// just saved from this session.
    mutating func adoptCurrentFrame() {
        map = .matched
    }

    mutating func unloadMap() {
        map = .none
    }

    /// Whether the session is still looking for the loaded map, so its world
    /// frame is not the map's.
    var isAwaitingMatch: Bool {
        if case .awaitingMatch = map { true } else { false }
    }

    mutating func update(_ camera: ARCamera.TrackingState) -> TrackingState {
        switch (map, camera) {
        case (.none, _):
            return .noMap
        case (.awaitingMatch(.started), .normal), (.awaitingMatch(.lostMap), .normal):
            return .relocalizing
        case (.awaitingMatch, .normal):
            map = .matched
            return .tracking
        case (.awaitingMatch, .limited(.relocalizing)):
            map = .awaitingMatch(.relocalizing)
            return .relocalizing
        case (.awaitingMatch(.relocalizing), .limited(.initializing)):
            map = .awaitingMatch(.lostMap)
            return .relocalizing
        case (.awaitingMatch(.started), _):
            map = .awaitingMatch(.running)
            return .relocalizing
        case (.awaitingMatch, _):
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
