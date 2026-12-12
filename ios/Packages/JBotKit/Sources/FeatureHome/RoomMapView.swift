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

/// The live map in either style, shared by the expanded map card and the
/// full-screen map. Switching crossfades, and 3D tilts in from the 2D framing.
/// 3D renders only while it is shown and the app is not in the background.
struct RoomMapView: View {
    let model: HomeModel
    let style: MapStyle
    @Binding var camera: MapCamera
    let showsCameraView: Bool
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            switch style {
            case .plan:
                LiveRoomMap(model: model)
                    .transition(.opacity)
            case .model:
                if scenePhase != .background {
                    RoomMap3DView(
                        source: model,
                        assets: model.sceneAssets,
                        camera: $camera,
                        showsCameraView: showsCameraView,
                    )
                    .transition(.opacity)
                }
            }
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
