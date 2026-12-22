import SwiftUI

/// Starts RealityKit and renders the 3D map once, invisibly, so the first 3D
/// map the user opens appears without the second-long stall of RealityKit's
/// first start. Add it where the 3D map may later show, from an idle moment
/// after launch; it renders for `duration` and then removes its 3D view, so
/// it costs nothing afterwards. The room meshes it builds stay in `assets`.
public struct RoomMapWarmUp: View {
    private let source: any RoomMapSource
    private let assets: RoomSceneAssets
    private let delay: Duration
    @State private var isRendering = false
    @State private var isDone = false
    @State private var camera = MapCamera()

    private static let duration = Duration.milliseconds(700)
    /// Large enough for a real drawable; the stall does not depend on the size.
    private static let side: CGFloat = 64

    public init(source: any RoomMapSource, assets: RoomSceneAssets, after delay: Duration) {
        self.source = source
        self.assets = assets
        self.delay = delay
    }

    public var body: some View {
        ZStack {
            if isRendering {
                RoomMap3DView(source: source, assets: assets, camera: $camera, showsCameraView: false)
                    .frame(width: Self.side, height: Self.side)
            }
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            guard !isDone else { return }
            do {
                try await Task.sleep(for: delay)
                isRendering = true
                try await Task.sleep(for: Self.duration)
            } catch {}
            isRendering = false
            isDone = true
        }
    }
}
