import Foundation
import Observation
import SwiftUI

public enum SessionState: Equatable, Sendable {
    case starting
    case running
    /// The camera is unavailable for now, e.g. the app is in the background or
    /// another app uses it. Tracking resumes and relocalizes on its own.
    case interrupted
    case cameraDenied
    /// This device cannot run world tracking.
    case unsupported
    case failed(String)
}

/// Why tracking is limited or not yet available.
public enum TrackingIssue: Equatable, Sendable {
    case initializing
    case excessiveMotion
    case insufficientFeatures
}

/// How completely the session has mapped its surroundings, from
/// `ARFrame.WorldMappingStatus`.
public enum MappingStatus: Comparable, Sendable {
    case notAvailable
    case limited
    case extending
    case mapped

    /// ARKit rates maps saved below `extending` as unlikely to relocalize.
    public var allowsSaving: Bool {
        self >= .extending
    }
}

/// The device's spatial stack: the back camera in tracking or camera mode,
/// tracking against the active room map, the pose and frame streams and room
/// scanning. `ARKitSpatialSession` on devices,
/// `SimulatedSpatialSession` in the simulator.
@MainActor
public protocol SpatialSession: AnyObject, Observable, Sendable {
    var depth: DepthFeed { get }
    var supportsDepth: Bool { get }
    var depthEnabled: Bool { get set }
    func sampleDepth() -> DepthGrid?
    var state: SessionState { get }
    var tracking: TrackingState { get }
    /// Set while tracking is limited or initializing.
    var trackingIssue: TrackingIssue? { get }
    /// When the current relocalization attempt started; nil unless relocalizing.
    var relocalizingSince: Date? { get }
    var maps: RoomMapLibrary { get }
    var poseSource: any PoseSource { get }
    /// Why this device cannot scan rooms now, for the user; nil when it can.
    var scanUnavailableReason: String? { get }
    /// The back camera's mode, lenses and tuning.
    var camera: any CameraControl { get }

    /// The newest camera frame each time the consumer asks for one, in either
    /// camera mode; frames are produced only while someone listens, and none
    /// during a room scan, which needs the phone's whole compute budget. See
    /// `CameraFrame` for how long a frame may be held.
    func cameraFrames() -> AsyncStream<CameraFrame>

    /// Starts the camera session and relocalizes against the active map. Asks
    /// for camera access first if the user has not decided yet.
    func start() async
    /// Makes `map` the active map and relocalizes against it; nil tracks
    /// without a map. Also restarts a relocalization that is not progressing.
    func activate(_ map: RoomMapRecord?)
    /// A new scan; only one may run at a time, and only when
    /// `scanUnavailableReason` is nil.
    func makeScan() -> any RoomScan
}

public extension SpatialSession {
    /// Deletes a saved map, deactivating it first if it is active.
    func delete(_ map: RoomMapRecord) throws {
        if maps.active?.id == map.id {
            activate(nil)
        }
        try maps.delete(map)
    }
}

public enum RoomScanPhase: Equatable, Sendable {
    case ready
    case capturing
    /// Capture ended; the final room layout is being built.
    case processing
    /// The layout is built; saving waits for `mappingStatus.allowsSaving`.
    case review
    case saving
    case saved(RoomMapRecord)
    case failed(String)
}

/// What the user should change while capturing, from RoomPlan.
public enum ScanGuidance: Sendable {
    case moveCloseToWall
    case moveAwayFromWall
    case slowDown
    case turnOnLight
    case lowTexture
}

public struct ScanProgress: Equatable, Sendable {
    public var walls = 0
    /// Doors, windows and open passages.
    public var openings = 0
    public var objects = 0

    public init(walls: Int = 0, openings: Int = 0, objects: Int = 0) {
        self.walls = walls
        self.openings = openings
        self.objects = objects
    }
}

/// One room capture on the shared session: capture, build the layout, then save
/// the layout and world map together as a new active map.
@MainActor
public protocol RoomScan: AnyObject, Observable, Sendable {
    var phase: RoomScanPhase { get }
    var mappingStatus: MappingStatus { get }
    var guidance: ScanGuidance? { get }
    var progress: ScanProgress { get }

    func start()
    /// Ends capture and builds the layout. The camera keeps tracking so the
    /// world map can keep improving until it is saved.
    func finish()
    /// Saves the map, makes it active and returns it. On failure the scan stays
    /// in `review` so the user can try again.
    func save(named name: String) async throws -> RoomMapRecord
    /// Abandons the scan and returns to the previously active map.
    func cancel()
    /// The live capture view; show it only while this scan is presented.
    func makeCaptureView() -> AnyView
}

public extension RoomScan {
    var canSave: Bool {
        phase == .review && mappingStatus.allowsSaving
    }
}

@MainActor
@Observable
public final class DepthFeed {
    public private(set) var revision: UInt64 = 0
    public var grid: DepthGrid? {
        didSet { revision &+= 1 }
    }

    public private(set) var epoch = 0

    func reset() {
        grid = nil
        epoch += 1
    }
}
