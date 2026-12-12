import JBotDesign
import JBotSpatial
import SwiftUI

/// The full-screen room scan: guidance, live capture, then naming and saving.
/// Present it with `fullScreenCover`; `onClose` runs after the map is saved
/// or the scan is abandoned.
public struct ScanFlowView: View {
    private let spatial: any SpatialSession
    private let onClose: () -> Void
    @State private var scan: (any RoomScan)?

    public init(spatial: any SpatialSession, onClose: @escaping () -> Void) {
        self.spatial = spatial
        self.onClose = onClose
    }

    public var body: some View {
        if let scan {
            ScanCaptureScreen(
                scan: scan,
                defaultName: String(localized: "Room \(spatial.maps.records.count + 1)"),
                onRestart: { self.scan = nil },
                onClose: onClose,
            )
        } else {
            ScanIntro(unavailableReason: spatial.scanUnavailableReason, onClose: onClose) {
                scan = spatial.makeScan()
            }
        }
    }
}

private struct ScanIntro: View {
    let unavailableReason: String?
    let onClose: () -> Void
    let onStart: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xLarge) {
                    Text("Walk around the room once so the robot can find its way in it.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                    Tip(
                        systemImage: "lightbulb",
                        title: "Turn on the lights",
                        message: "Scanning needs a well-lit room. Open doors you want the robot to drive through.",
                    )
                    Tip(
                        systemImage: "figure.walk",
                        title: "Go slowly along the walls",
                        message: "Point the camera at every wall, door and window until it is outlined.",
                    )
                    Tip(
                        systemImage: "arrow.down.to.line",
                        title: "Include the robot’s view",
                        message: "Sweep the room once more with the phone held low, near the floor, so the robot can recognise the room from down there.",
                    )
                }
                .padding(Spacing.xLarge)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .safeAreaBar(edge: .bottom) {
                VStack(spacing: Spacing.small) {
                    if let unavailableReason {
                        Text(unavailableReason)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    Button(action: onStart) {
                        Text("Start Scanning")
                            .frame(maxWidth: 420)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(unavailableReason != nil)
                }
                .padding(Spacing.large)
            }
            .navigationTitle("Scan Room")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close, action: onClose)
                }
            }
        }
    }
}

private struct Tip: View {
    let systemImage: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.large) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                Text(title)
                    .font(.headline)
                Text(message)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ScanCaptureScreen: View {
    let scan: any RoomScan
    let defaultName: String
    let onRestart: () -> Void
    let onClose: () -> Void

    @State private var captureView: AnyView?
    @State private var isConfirmingCancel = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            captureView
            // Controls stay in the top row: RoomPlan draws its instructions and the
            // growing room model over the rest of the view, the model along the bottom.
            VStack {
                HStack(spacing: Spacing.medium) {
                    GlassIconButton("Cancel Scan", systemImage: "xmark") {
                        if scan.progress.walls > 0 {
                            isConfirmingCancel = true
                        } else {
                            cancel()
                        }
                    }
                    Spacer(minLength: 0)
                    if scan.phase == .capturing {
                        MapQualityChip(status: scan.mappingStatus)
                        Spacer(minLength: 0)
                        GlassCapsuleButton("Done", systemImage: "checkmark") { scan.finish() }
                            .disabled(scan.progress.walls == 0)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.large)
            .padding(.vertical, Spacing.small)
            // The capture view is always a dark camera image.
            .environment(\.colorScheme, .dark)
        }
        .animation(Motion.panel(reduceMotion: reduceMotion), value: scan.phase)
        .sheet(isPresented: .constant(isReviewing)) {
            SaveRoomSheet(scan: scan, defaultName: defaultName, onRestart: restart, onDiscard: cancel, onSaved: onClose)
        }
        .confirmationDialog("Discard this scan?", isPresented: $isConfirmingCancel, titleVisibility: .visible) {
            Button("Discard Scan", role: .destructive, action: cancel)
        }
        .onAppear {
            if captureView == nil {
                captureView = scan.makeCaptureView()
            }
            scan.start()
        }
    }

    private var isReviewing: Bool {
        switch scan.phase {
        case .ready, .capturing: false
        case .processing, .review, .saving, .saved, .failed: true
        }
    }

    private func cancel() {
        scan.cancel()
        onClose()
    }

    private func restart() {
        scan.cancel()
        onRestart()
    }
}

private struct MapQualityChip: View {
    let status: MappingStatus

    var body: some View {
        StatusChip(status.qualityTitle, tone: status.qualityTone)
            .accessibilityLabel(Text("Map quality: \(status.qualityTitle)"))
    }
}

struct MapQualityLabel: View {
    let status: MappingStatus

    var body: some View {
        StatusLabel(status.qualityTitle, tone: status.qualityTone)
            .accessibilityLabel(Text("Map quality: \(status.qualityTitle)"))
    }
}

private extension MappingStatus {
    var qualityTitle: String {
        switch self {
        case .notAvailable: String(localized: "Map starting")
        case .limited: String(localized: "Keep scanning")
        case .extending: String(localized: "Map good")
        case .mapped: String(localized: "Map excellent")
        }
    }

    var qualityTone: StatusTone {
        switch self {
        case .notAvailable: .neutral
        case .limited: .pending
        case .extending, .mapped: .positive
        }
    }
}

struct ScanCounts: CustomStringConvertible {
    let progress: ScanProgress

    var description: String {
        let counts = AttributedString(localized: """
        ^[\(progress.walls) wall](inflect: true) · ^[\(progress.openings) opening](inflect: true) · \
        ^[\(progress.objects) object](inflect: true)
        """)
        return String(counts.characters)
    }
}
