import JBotDesign
import JBotMap
import SwiftUI

enum MapStyle: String {
    /// Top-down floor plan.
    case plan = "2d"
    /// Orbitable 3D room.
    case model = "3d"

    var systemImage: String {
        switch self {
        case .plan: "view.2d"
        case .model: "view.3d"
        }
    }

    /// For a button that switches to this style.
    var switchTitle: LocalizedStringKey {
        switch self {
        case .plan: "Show in 2D"
        case .model: "Show in 3D"
        }
    }

    static var options: [SegmentOption<MapStyle>] {
        [
            .init("2D", systemImage: "view.2d", value: .plan),
            .init("3D", systemImage: "view.3d", value: .model),
        ]
    }
}

/// Keep the plan visible until the renderer has produced a camera frame.
/// A short grace period lets quick reversals reuse the scene without keeping
/// RealityKit running while the user stays in the floor plan.
struct RoomMapView: View {
    let model: HomeModel
    let style: MapStyle
    @Binding var camera: MapCamera
    let showsCameraView: Bool
    @Environment(\.scenePhase) private var scenePhase

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mounted = false
    @State private var ready = false
    @State private var showPlan = true

    var body: some View {
        let wantsModel = style == .model && scenePhase != .background
        let visible = wantsModel && ready
        ZStack {
            if showPlan || !visible {
                LiveRoomMap(model: model)
                    .opacity(visible ? 0 : 1)
                    .accessibilityHidden(visible)
                    .transition(.opacity)
            }
            if mounted, scenePhase != .background {
                RoomMap3DView(
                    source: model,
                    assets: model.sceneAssets,
                    camera: $camera,
                    showsCameraView: wantsModel && showsCameraView,
                    onReady: { ready = true },
                )
                .opacity(visible ? 1 : 0)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
                .transition(.identity)
            }
        }
        .animation(Motion.selection(reduceMotion: reduceMotion), value: visible)
        .task(id: wantsModel) {
            if wantsModel {
                mounted = true
            } else {
                if mounted, scenePhase != .background {
                    do { try await Task.sleep(for: .milliseconds(950)) } catch { return }
                }
                ready = false
                mounted = false
            }
        }
        .task(id: visible) {
            showPlan = true
            if visible {
                do { try await Task.sleep(for: .milliseconds(360)) } catch { return }
                showPlan = false
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { ready = false; mounted = false }
        }
    }
}

/// Says why the map is empty.
struct NoRoomMapHint: View {
    var body: some View {
        Text("No room map yet")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
            .hudChrome()
    }
}

extension MapFollow {
    /// Off, then centred, then along the heading, then off again, like Maps.
    var next: MapFollow {
        switch self {
        case .off: .centred
        case .centred: .heading
        case .heading: .off
        }
    }

    var systemImage: String {
        switch self {
        case .off: "location"
        case .centred: "location.fill"
        case .heading: "location.north.line.fill"
        }
    }

    var accessibilityValue: Text {
        switch self {
        case .off: Text("Off")
        case .centred: Text("Centred on the robot")
        case .heading: Text("Centred, facing the robot’s heading")
        }
    }
}
