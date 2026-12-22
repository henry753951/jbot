import JBotMap
import JBotSpatial
import SwiftUI

struct RouteOverlay: View {
    let model: HomeModel
    @State private var angle: Double?
    @State private var sensorSize = CGSize.zero

    var body: some View {
        if let route = model.route, let pose = model.pose {
            Canvas { context, size in
                guard let angle else { return }
                let geometry = CameraViewGeometry(viewRotationAngle: angle, sensorSize: sensorSize, viewSize: size)
                route.draw(in: &context, pose: pose, geometry: geometry)
            }
            .task {
                for await frame in model.spatial.cameraFrames() {
                    let rotation = frame.tracking == .tracking ? frame.viewRotationAngle : nil
                    if rotation != angle { angle = rotation }
                    if frame.imageSize != sensorSize { sensorSize = frame.imageSize }
                }
                angle = nil
            }
            .accessibilityHidden(true)
        }
    }
}
