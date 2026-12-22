import Foundation
import JBotContracts
import Observation
import simd
import SwiftUI

/// A scripted scan: progress and map quality rise over a few seconds, and
/// saving stores `sampleRoom` with an empty world map.
@MainActor
@Observable
final class SimulatedRoomScan: RoomScan {
    private(set) var phase = RoomScanPhase.ready
    private(set) var mappingStatus = MappingStatus.notAvailable
    private(set) var guidance: ScanGuidance?
    private(set) var progress = ScanProgress()

    @ObservationIgnored private let owner: SimulatedSpatialSession
    @ObservationIgnored private var script: Task<Void, Never>?

    init(owner: SimulatedSpatialSession) {
        self.owner = owner
    }

    func start() {
        guard phase == .ready else { return }
        owner.beginScan()
        phase = .capturing
        script = Task {
            let steps: [(MappingStatus, ScanGuidance?, ScanProgress)] = [
                (.limited, nil, ScanProgress(walls: 1)),
                (.limited, .slowDown, ScanProgress(walls: 2, openings: 1)),
                (.extending, nil, ScanProgress(walls: 3, openings: 2, objects: 1)),
                (.extending, nil, ScanProgress(walls: 4, openings: 3, objects: 2)),
                (.mapped, nil, ScanProgress(walls: 4, openings: 3, objects: 3)),
            ]
            for (status, guidance, progress) in steps {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                mappingStatus = status
                self.guidance = phase == .capturing ? guidance : nil
                if phase == .capturing {
                    self.progress = progress
                }
            }
        }
    }

    func finish() {
        guard phase == .capturing else { return }
        phase = .processing
        guidance = nil
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard phase == .processing else { return }
            progress = ScanProgress(walls: 4, openings: 3, objects: 3)
            phase = .review
        }
    }

    func save(named name: String) async throws -> RoomMapRecord {
        precondition(canSave, "save(named:) requires canSave")
        phase = .saving
        let record = RoomMapRecord(id: UUID(), name: name, createdAt: .now)
        do {
            try await owner.maps.add(record, worldMap: Data(), layout: Self.sampleRoom(record), room: nil)
        } catch {
            phase = .review
            throw error
        }
        script?.cancel()
        owner.endScan(saved: true)
        phase = .saved(record)
        return record
    }

    func cancel() {
        script?.cancel()
        switch phase {
        case .capturing, .processing, .review, .failed:
            owner.endScan(saved: false)
        case .ready, .saving, .saved:
            break
        }
    }

    func makeCaptureView() -> AnyView {
        AnyView(
            Color.black
                .overlay {
                    Text("Simulated room capture")
                        .foregroundStyle(.secondary)
                }
                .ignoresSafeArea(),
        )
    }

    /// A 4.4 × 3.2 m room around `SimulatedPoseSource`'s figure-eight.
    static func sampleRoom(_ record: RoomMapRecord) -> JBRoomMap {
        func element(
            _ kind: RoomMapBuilder.Element.Kind,
            at position: SIMD3<Float>,
            yaw: Float = 0,
            size: SIMD3<Float>,
        ) -> RoomMapBuilder.Element {
            var transform = simd_float4x4(simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)))
            transform.columns.3 = SIMD4(position, 1)
            return .init(kind: kind, transform: transform, dimensions: size)
        }
        var floor = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
        floor.columns.3 = SIMD4(0, 0, 0, 1)
        let elements: [RoomMapBuilder.Element] = [
            element(.surface(.wall), at: [0, 1.25, -1.6], size: [4.4, 2.5, 0]),
            element(.surface(.wall), at: [0, 1.25, 1.6], yaw: .pi, size: [4.4, 2.5, 0]),
            element(.surface(.wall), at: [2.2, 1.25, 0], yaw: -.pi / 2, size: [3.2, 2.5, 0]),
            element(.surface(.wall), at: [-2.2, 1.25, 0], yaw: .pi / 2, size: [3.2, 2.5, 0]),
            element(.surface(.door), at: [1.2, 1.0, 1.6], yaw: .pi, size: [0.9, 2.0, 0]),
            element(.surface(.window), at: [-1.0, 1.4, -1.6], size: [1.2, 1.2, 0]),
            element(.surface(.opening), at: [-2.2, 1.0, 0.6], yaw: .pi / 2, size: [1.0, 2.0, 0]),
            .init(
                kind: .surface(.floor),
                transform: floor,
                dimensions: [4.4, 3.2, 0],
                polygonCorners: [[-2.2, -1.6, 0], [2.2, -1.6, 0], [2.2, 1.6, 0], [-2.2, 1.6, 0]],
            ),
            element(.object("sofa"), at: [-1.2, 0.4, 1.15], yaw: .pi, size: [2.0, 0.8, 0.8]),
            element(.object("table"), at: [0.9, 0.375, -1.05], size: [1.2, 0.75, 0.7]),
            element(.object("storage"), at: [1.95, 0.9, 0.2], yaw: -.pi / 2, size: [1.0, 1.8, 0.4]),
        ]
        var map = RoomMapBuilder.roomMap(
            id: record.id,
            name: record.name,
            scannedAt: record.createdAt,
            elements: elements,
        )
        map.sections = [
            RoomMapBuilder.section(.livingRoom, center: [-1, 0, 0.5]),
            RoomMapBuilder.section(.diningRoom, center: [1, 0, -0.5]),
        ]
        return map
    }
}
