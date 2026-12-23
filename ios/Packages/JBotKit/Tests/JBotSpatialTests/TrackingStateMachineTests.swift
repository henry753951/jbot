import ARKit
@testable import JBotSpatial
import Testing

struct TrackingStateMachineTests {
    @Test func `without a map every state is noMap`() {
        var machine = TrackingStateMachine()
        #expect(machine.update(.normal) == .noMap)
        #expect(machine.update(.limited(.excessiveMotion)) == .noMap)
        #expect(machine.update(.notAvailable) == .noMap)
    }

    @Test func `a loaded map relocalizes until ARKit reports normal after the reset`() {
        var machine = TrackingStateMachine()
        machine.loadMap()
        // A frame from the previous run, still in flight.
        #expect(machine.update(.normal) == .relocalizing)
        #expect(machine.update(.notAvailable) == .relocalizing)
        #expect(machine.update(.limited(.initializing)) == .relocalizing)
        #expect(machine.update(.limited(.excessiveMotion)) == .relocalizing)
        #expect(machine.update(.limited(.relocalizing)) == .relocalizing)
        #expect(machine.update(.normal) == .tracking)
    }

    @Test func `tracking that restarts without the map is not a match`() {
        var machine = TrackingStateMachine()
        machine.loadMap()
        _ = machine.update(.limited(.initializing))
        _ = machine.update(.limited(.relocalizing))
        // As recorded on an iPhone when the session was re-run without its map.
        #expect(machine.update(.limited(.initializing)) == .relocalizing)
        #expect(machine.update(.normal) == .relocalizing)
        #expect(machine.isAwaitingMatch)

        _ = machine.update(.limited(.relocalizing))
        #expect(machine.update(.normal) == .tracking)
        #expect(!machine.isAwaitingMatch)
    }

    @Test func `after matching, degraded tracking is limited and relocalizing is reported`() {
        var machine = TrackingStateMachine()
        machine.loadMap()
        _ = machine.update(.limited(.relocalizing))
        _ = machine.update(.normal)
        #expect(machine.update(.limited(.insufficientFeatures)) == .limited)
        #expect(machine.update(.notAvailable) == .limited)
        #expect(machine.update(.limited(.relocalizing)) == .relocalizing)
        #expect(machine.update(.normal) == .tracking)
    }

    @Test func `a saved scan tracks in its own frame immediately`() {
        var machine = TrackingStateMachine()
        machine.adoptCurrentFrame()
        #expect(machine.update(.normal) == .tracking)
    }

    @Test func `unloading returns to noMap and a new load relocalizes again`() {
        var machine = TrackingStateMachine()
        machine.adoptCurrentFrame()
        machine.unloadMap()
        #expect(machine.update(.normal) == .noMap)
        machine.loadMap()
        #expect(machine.update(.normal) == .relocalizing)
    }

    @Test func `issues name the reason for limited tracking`() {
        #expect(TrackingStateMachine.issue(.normal) == nil)
        #expect(TrackingStateMachine.issue(.limited(.relocalizing)) == nil)
        #expect(TrackingStateMachine.issue(.notAvailable) == .initializing)
        #expect(TrackingStateMachine.issue(.limited(.initializing)) == .initializing)
        #expect(TrackingStateMachine.issue(.limited(.excessiveMotion)) == .excessiveMotion)
        #expect(TrackingStateMachine.issue(.limited(.insufficientFeatures)) == .insufficientFeatures)
    }

    @Test func `image orientation follows the view rotation angle`() {
        #expect(CameraFrame.orientation(forViewRotationAngle: 0) == .up)
        #expect(CameraFrame.orientation(forViewRotationAngle: 90) == .right)
        #expect(CameraFrame.orientation(forViewRotationAngle: 180) == .down)
        #expect(CameraFrame.orientation(forViewRotationAngle: 270) == .left)
        #expect(CameraFrame.orientation(forViewRotationAngle: 359.6) == .up)
    }
}
