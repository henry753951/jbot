import JBotDesign
import RealityKit
import SwiftUI
import UIKit

/// The room in 3D with the camera at its full pose: a glyph at its true height
/// and orientation showing the live picture, a drop line to its point on the
/// floor, and the trail, all at the same (x, z) as the 2D map.
/// `showsCameraView` shows the glyph and its live picture; without it only
/// the drop line and floor point mark the camera. One finger orbits, a pinch zooms, two fingers pan and a
/// double tap frames the room again.
///
/// It renders only while it is in the view hierarchy; remove it to stop
/// rendering. Room meshes live in `assets` and the view in `camera`, so
/// removing and adding it back rebuilds neither.
public struct RoomMap3DView: View {
    private let source: any RoomMapSource
    private let assets: RoomSceneAssets
    @Binding private var camera: MapCamera
    private let showsCameraView: Bool
    private let onReady: (() -> Void)?
    @State private var selection: String?
    @State private var controller = RoomSceneController()
    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        source: any RoomMapSource,
        assets: RoomSceneAssets,
        camera: Binding<MapCamera>,
        showsCameraView: Bool,
        onReady: (() -> Void)? = nil,
    ) {
        self.source = source
        self.assets = assets
        _camera = camera
        self.showsCameraView = showsCameraView
        self.onReady = onReady
    }

    public var body: some View {
        let controller = controller
        let binding = $camera
        GeometryReader { proxy in
            let lens = MapLens(size: proxy.size)
            let palette = ScenePalette(environment)
            RealityView { content in
                controller.onFirstFrame = onReady
                controller.makeScene(in: &content)
            } update: { _ in
                controller.configure(
                    source: source,
                    assets: assets,
                    lens: lens,
                    palette: palette,
                    reducesMotion: reduceMotion,
                    showsCameraView: showsCameraView,
                    camera: binding.wrappedValue,
                    onFollowChange: { binding.wrappedValue.follow = $0 },
                )
            }
            .overlay {
                MapGestureSurface(controller: controller, selection: $selection)
            }
            .accessibilityHidden(true)
        }
        .overlay {
            PoseReadout(source: source)
                .accessibilityAction(named: Text("Reset View")) {
                    controller.reset()
                }
        }
        .overlay {
            if let selection {
                Text(selection).font(.callout.weight(.medium))
                    .padding(.horizontal, Spacing.medium).padding(.vertical, Spacing.small)
                    .background(.regularMaterial, in: Capsule())
                    .allowsHitTesting(false)
                    .task(id: selection) {
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                        self.selection = nil
                    }
            }
        }
        .onDisappear {
            controller.stop()
            camera = controller.memory(keeping: camera)
        }
    }
}

/// The map for VoiceOver. Reads the pose in its own body so only this leaf,
/// not the 3D view, updates per pose.
private struct PoseReadout: View {
    let source: any RoomMapSource

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(Text("Map"))
            .accessibilityValue(Text(mapPose: source.pose))
    }
}

/// Orbit, pan, pinch and double-tap for the 3D map, through UIKit recognizers
/// because SwiftUI has no two-finger drag.
private struct MapGestureSurface: UIViewRepresentable {
    let controller: RoomSceneController
    @Binding var selection: String?

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.accessibilityElementsHidden = true
        let coordinator = context.coordinator
        let orbit = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.orbit(_:)))
        orbit.maximumNumberOfTouches = 1
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.pan(_:)))
        pan.minimumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.pinch(_:)))
        let reset = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.reset(_:)))
        reset.numberOfTapsRequired = 2
        let pick = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.pick(_:)))
        pick.require(toFail: reset)
        coordinator.simultaneous = [pan, pinch]
        for recognizer in [orbit, pan, pinch, reset, pick] {
            recognizer.delegate = coordinator
            view.addGestureRecognizer(recognizer)
        }
        return view
    }

    func updateUIView(_: UIView, context: Context) {
        context.coordinator.controller = controller
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, selection: $selection)
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var controller: RoomSceneController
        var simultaneous: [UIGestureRecognizer] = []

        let selection: Binding<String?>

        @objc func pick(_ recognizer: UITapGestureRecognizer) {
            selection.wrappedValue = controller.furnitureName(at: recognizer.location(in: recognizer.view))
        }

        init(controller: RoomSceneController, selection: Binding<String?>) {
            self.selection = selection
            self.controller = controller
        }

        @objc func orbit(_ recognizer: UIPanGestureRecognizer) {
            if let translation = translation(of: recognizer) {
                controller.orbit(by: translation)
            }
        }

        @objc func pan(_ recognizer: UIPanGestureRecognizer) {
            if let translation = translation(of: recognizer) {
                controller.pan(by: translation)
            }
        }

        @objc func pinch(_ recognizer: UIPinchGestureRecognizer) {
            switch recognizer.state {
            case .began:
                controller.beginGesture()
            case .changed:
                controller.zoom(by: recognizer.scale)
                recognizer.scale = 1
            default:
                break
            }
        }

        @objc func reset(_: UITapGestureRecognizer) {
            controller.reset()
        }

        /// The movement since the last call, so changes apply as increments.
        private func translation(of recognizer: UIPanGestureRecognizer) -> CGSize? {
            switch recognizer.state {
            case .began:
                controller.beginGesture()
                fallthrough
            case .changed:
                let translation = recognizer.translation(in: recognizer.view)
                recognizer.setTranslation(.zero, in: recognizer.view)
                return CGSize(width: translation.x, height: translation.y)
            default:
                return nil
            }
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer,
        ) -> Bool {
            simultaneous.contains(recognizer) && simultaneous.contains(other)
        }
    }
}
