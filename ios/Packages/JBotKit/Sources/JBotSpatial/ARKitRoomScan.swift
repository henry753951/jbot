import ARKit
import JBotContracts
import Observation
import os
import RoomPlan
import SwiftUI

/// A RoomPlan capture on the spatial session's `ARSession`, shown through
/// RoomPlan's own `RoomCaptureView`.
@MainActor
@Observable
final class ARKitRoomScan: RoomScan {
    private(set) var phase = RoomScanPhase.ready
    private(set) var mappingStatus = MappingStatus.notAvailable
    private(set) var guidance: ScanGuidance?
    private(set) var progress = ScanProgress()

    @ObservationIgnored private let owner: ARKitSpatialSession
    @ObservationIgnored private let captureView: RoomCaptureView
    @ObservationIgnored private let captureDelegate = CaptureDelegate()
    @ObservationIgnored private var room: CapturedRoom?
    @ObservationIgnored private var mappingTask: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "JBotSpatial", category: "Scan")

    init(owner: ARKitSpatialSession) {
        self.owner = owner
        captureView = RoomCaptureView(frame: .zero, arSession: owner.session)
        captureDelegate.scan = self
        captureView.captureSession.delegate = captureDelegate
    }

    func start() {
        guard phase == .ready else { return }
        owner.beginScan()
        var configuration = RoomCaptureSession.Configuration()
        configuration.isCoachingEnabled = true
        captureView.captureSession.run(configuration: configuration)
        phase = .capturing
        logger.info("Capture started")
        followMappingStatus()
    }

    func finish() {
        guard phase == .capturing else { return }
        phase = .processing
        guidance = nil
        logger.info("Capture finishing; keeping the AR session running")
        captureView.captureSession.stop(pauseARSession: false)
    }

    func save(named name: String) async throws -> RoomMapRecord {
        guard canSave, let room else {
            preconditionFailure("save(named:) requires canSave")
        }
        phase = .saving
        logger.info("Saving with mapping status \(String(describing: self.mappingStatus))")
        do {
            let worldMap = try await owner.archivedWorldMap()
            let record = RoomMapRecord(id: UUID(), name: name, createdAt: .now)
            let (layout, roomJSON) = try await Self.encode(room, as: record)
            try await owner.maps.add(record, worldMap: worldMap, layout: layout, room: roomJSON)
            owner.endScan(saved: true)
            mappingTask?.cancel()
            phase = .saved(record)
            return record
        } catch {
            logger.error("Saving failed: \(error.localizedDescription)")
            phase = .review
            throw error
        }
    }

    func cancel() {
        mappingTask?.cancel()
        switch phase {
        case .capturing:
            captureView.captureSession.stop(pauseARSession: false)
            fallthrough
        case .processing, .review, .failed:
            logger.info("Scan cancelled")
            owner.endScan(saved: false)
        case .ready, .saving, .saved:
            break
        }
    }

    func makeCaptureView() -> AnyView {
        AnyView(CaptureViewHost(view: captureView).ignoresSafeArea())
    }

    fileprivate func didStart() {
        owner.logScanSession("RoomPlan started")
    }

    fileprivate func didUpdate(_ progress: ScanProgress) {
        self.progress = progress
    }

    fileprivate func didProvide(_ guidance: ScanGuidance?) {
        guard phase == .capturing else { return }
        self.guidance = guidance
    }

    fileprivate func didEnd(with data: CapturedRoomData, error: String?) {
        owner.logScanSession("RoomPlan stopped")
        guard phase == .processing || phase == .capturing else { return }
        if let error {
            logger.error("Capture ended with error: \(error)")
            phase = .failed(error)
            return
        }
        phase = .processing
        Task {
            do {
                let room = try await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data)
                logger.info("Room built: \(room.walls.count) walls, \(room.objects.count) objects")
                guard phase == .processing else { return }
                self.room = room
                progress = ScanProgress(room)
                phase = .review
            } catch {
                logger.error("Building the room failed: \(error.localizedDescription)")
                phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Polled rather than taken from the session delegate, which RoomPlan may
    /// take over while it captures.
    private func followMappingStatus() {
        mappingTask = Task {
            while !Task.isCancelled {
                let status = owner.mappingStatus
                if status != mappingStatus {
                    logger.info("Mapping \(String(describing: self.mappingStatus)) -> \(String(describing: status))")
                    mappingStatus = status
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    @concurrent
    private nonisolated static func encode(
        _ room: CapturedRoom,
        as record: RoomMapRecord,
    ) async throws -> (JBRoomMap, Data) {
        let layout = RoomMapBuilder.roomMap(from: room, id: record.id, name: record.name, scannedAt: record.createdAt)
        return try (layout, JSONEncoder().encode(room))
    }
}

/// RoomPlan's delegate; its threading is undocumented, so every callback hops
/// to the main actor with `Sendable` values only.
private final class CaptureDelegate: RoomCaptureSessionDelegate {
    weak var scan: ARKitRoomScan?

    func captureSession(_: RoomCaptureSession, didStartWith _: RoomCaptureSession.Configuration) {
        let scan = scan
        Task { @MainActor in scan?.didStart() }
    }

    func captureSession(_: RoomCaptureSession, didUpdate room: CapturedRoom) {
        let scan = scan
        Task { @MainActor in scan?.didUpdate(ScanProgress(room)) }
    }

    func captureSession(_: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        let guidance = ScanGuidance(instruction)
        let scan = scan
        Task { @MainActor in scan?.didProvide(guidance) }
    }

    func captureSession(_: RoomCaptureSession, didEndWith data: CapturedRoomData, error: (any Error)?) {
        let message = error?.localizedDescription
        let scan = scan
        Task { @MainActor in scan?.didEnd(with: data, error: message) }
    }
}

private struct CaptureViewHost: UIViewRepresentable {
    let view: RoomCaptureView

    func makeUIView(context _: Context) -> RoomCaptureView {
        view
    }

    func updateUIView(_: RoomCaptureView, context _: Context) {}
}

private extension ScanProgress {
    init(_ room: CapturedRoom) {
        self.init(
            walls: room.walls.count,
            openings: room.doors.count + room.windows.count + room.openings.count,
            objects: room.objects.count,
        )
    }
}

private extension ScanGuidance {
    init?(_ instruction: RoomCaptureSession.Instruction) {
        switch instruction {
        case .moveCloseToWall: self = .moveCloseToWall
        case .moveAwayFromWall: self = .moveAwayFromWall
        case .slowDown: self = .slowDown
        case .turnOnLight: self = .turnOnLight
        case .lowTexture: self = .lowTexture
        case .normal: return nil
        @unknown default: return nil
        }
    }
}
