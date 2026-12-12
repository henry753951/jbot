import CoreGraphics
import JBotSpatial
import simd
import Testing

struct SimulatedPoseSourceTests {
    let source = SimulatedPoseSource(tracking: .tracking, period: .seconds(20))

    @Test func `path is a closed loop`() {
        let start = source.pose(at: .zero)
        let end = source.pose(at: .seconds(20))
        #expect(simd_distance(start.position, end.position) < 1e-4)
        #expect(simd_distance(start.planarHeading, end.planarHeading) < 1e-4)
    }

    @Test func `path is smooth and stays a little above the floor`() {
        let step = Duration.milliseconds(50)
        var previous = source.pose(at: .zero)
        for index in 1 ... 400 {
            let pose = source.pose(at: step * index)
            #expect(simd_distance(previous.position, pose.position) < 0.05)
            #expect((0.1 ... 0.4).contains(pose.position.y))
            #expect(abs(simd_dot(pose.orientation.act(SIMD3(0, 0, -1)), SIMD3(0, 1, 0))) < 0.3)
            previous = pose
        }
    }

    @Test func `the camera tilts and rolls along the way`() {
        let poses = (0 ..< 80).map { source.pose(at: .milliseconds(250) * $0) }
        let pitches = poses.map { asin($0.orientation.act(SIMD3(0, 0, -1)).y) }
        let rolls = poses.map { asin($0.orientation.act(SIMD3(1, 0, 0)).y) }
        #expect((pitches.max() ?? 0) > 0.15 && (pitches.min() ?? 0) < -0.15)
        #expect((rolls.max() ?? 0) > 0.1 && (rolls.min() ?? 0) < -0.1)
        #expect(poses.allSatisfy { $0.lens != nil })
    }

    @Test func `a lens comes from ARKit intrinsics`() {
        let lens = CameraLens(
            intrinsics: simd_float3x3(diagonal: SIMD3(1000, 1000, 1)),
            imageSize: CGSize(width: 2000, height: 1000),
        )
        #expect(abs(lens.horizontalFieldOfView - .pi / 2) < 1e-5)
        #expect(abs(lens.verticalFieldOfView - 2 * atan(0.5)) < 1e-5)
    }

    @Test func `heading follows direction of travel`() {
        for index in 0 ..< 40 {
            let time = Duration.milliseconds(500) * index
            let here = source.pose(at: time)
            let ahead = source.pose(at: time + .milliseconds(10))
            let travel = simd_normalize(SIMD2(ahead.position.x - here.position.x, ahead.position.z - here.position.z))
            #expect(simd_dot(travel, here.planarHeading) > 0.99)
        }
    }

    @Test func `contract carries pose and tracking`() {
        let pose = SimulatedPoseSource(tracking: .noMap).pose(at: .seconds(3))
        let contract = pose.contract(capturedAtUnixNs: 42)
        #expect(contract.tracking == .noMap)
        #expect(contract.pose.position.x == pose.position.x)
        #expect(contract.pose.position.z == pose.position.z)
        #expect(contract.pose.orientation.w == pose.orientation.real)
        #expect(contract.capturedAtUnixNs == 42)
    }

    @Test(.timeLimit(.minutes(1))) func `stream delivers successive poses`() async throws {
        let fast = SimulatedPoseSource(tracking: .tracking, sampleRate: 100)
        var iterator = fast.poses().makeAsyncIterator()
        let first = try #require(await iterator.next())
        let second = try #require(await iterator.next())
        #expect(second.capturedAt > first.capturedAt)
        #expect(second.tracking == .tracking)
    }
}
