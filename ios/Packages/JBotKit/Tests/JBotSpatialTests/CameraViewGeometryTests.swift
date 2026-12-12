import CoreGraphics
import ImageIO
import JBotSpatial
import Testing

struct CameraViewGeometryTests {
    private static let sensor = CGSize(width: 1920, height: 1440)

    @Test(arguments: [0.0, 90, 180, 270])
    func `sensor and upright points map back and forth`(angle: Double) {
        let geometry = CameraViewGeometry(
            viewRotationAngle: angle,
            sensorSize: Self.sensor,
            viewSize: .init(width: 390, height: 844),
        )
        for point in [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.75, y: 0.4), CGPoint(x: 1, y: 0)] {
            let back = geometry.sensorPoint(fromUpright: geometry.uprightPoint(fromSensor: point))
            #expect(abs(back.x - point.x) < 1e-9 && abs(back.y - point.y) < 1e-9)
        }
    }

    @Test func `portrait shows the sensor's left edge at the top and its bottom edge on the left`() {
        let geometry = CameraViewGeometry(
            viewRotationAngle: 90,
            sensorSize: Self.sensor,
            viewSize: .init(width: 390, height: 844),
        )
        #expect(geometry.orientation == .right)
        #expect(geometry.uprightSize == CGSize(width: 1440, height: 1920))
        #expect(geometry.sensorPoint(fromUpright: CGPoint(x: 0, y: 0)) == CGPoint(x: 0, y: 1))
        #expect(geometry.sensorPoint(fromUpright: CGPoint(x: 1, y: 0)) == CGPoint(x: 0, y: 0))
    }

    @Test func `upside-down portrait and landscape left turn the other way`() {
        let upsideDown = CameraViewGeometry(
            viewRotationAngle: 270,
            sensorSize: Self.sensor,
            viewSize: .init(width: 390, height: 844),
        )
        #expect(upsideDown.orientation == .left)
        #expect(upsideDown.sensorPoint(fromUpright: CGPoint(x: 0, y: 0)) == CGPoint(x: 1, y: 0))
        let landscapeLeft = CameraViewGeometry(
            viewRotationAngle: 180,
            sensorSize: Self.sensor,
            viewSize: .init(width: 844, height: 390),
        )
        #expect(landscapeLeft.orientation == .down)
        #expect(landscapeLeft.sensorPoint(fromUpright: CGPoint(x: 0, y: 0)) == CGPoint(x: 1, y: 1))
        let landscapeRight = CameraViewGeometry(
            viewRotationAngle: 0,
            sensorSize: Self.sensor,
            viewSize: .init(width: 844, height: 390),
        )
        #expect(landscapeRight.orientation == .up)
        #expect(landscapeRight.sensorPoint(fromUpright: CGPoint(x: 0.3, y: 0.6)) == CGPoint(x: 0.3, y: 0.6))
    }

    @Test func `the image fills the view and overflows along one axis, centred`() {
        let geometry = CameraViewGeometry(
            viewRotationAngle: 90,
            sensorSize: Self.sensor,
            viewSize: .init(width: 390, height: 844),
        )
        let frame = geometry.imageFrame
        // 1440 × 1920 scaled by 844 / 1920 is 633 × 844.
        #expect(abs(frame.height - 844) < 1e-9)
        #expect(abs(frame.width - 633) < 1e-9)
        #expect(abs(frame.midX - 195) < 1e-9)
        #expect(geometry.viewPoint(fromUpright: CGPoint(x: 0.5, y: 0.5)) == CGPoint(x: 195, y: 422))
        let view = CGPoint(x: 100, y: 700)
        let back = geometry.viewPoint(fromUpright: geometry.uprightPoint(fromView: view))
        #expect(abs(back.x - view.x) < 1e-9 && abs(back.y - view.y) < 1e-9)
    }

    @Test(arguments: [0.0, 90, 180, 270])
    func `the shader transform samples the sensor point under each view point`(angle: Double) {
        let viewSize = CGSize(width: 390, height: 844)
        let geometry = CameraViewGeometry(viewRotationAngle: angle, sensorSize: Self.sensor, viewSize: viewSize)
        for normalized in [CGPoint(x: 0, y: 0), CGPoint(x: 0.25, y: 0.8), CGPoint(x: 1, y: 1)] {
            let viaTransform = normalized.applying(geometry.viewToSensor)
            let direct = geometry.sensorPoint(fromUpright: geometry.uprightPoint(fromView: CGPoint(
                x: normalized.x * viewSize.width,
                y: normalized.y * viewSize.height,
            )))
            #expect(abs(viaTransform.x - direct.x) < 1e-9 && abs(viaTransform.y - direct.y) < 1e-9)
        }
    }
}
