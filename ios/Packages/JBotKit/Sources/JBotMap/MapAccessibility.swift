import Foundation
import JBotSpatial
import SwiftUI

public extension Text {
    /// Where the device is on the map and which way it faces, for VoiceOver.
    init(mapPose pose: DevicePose?) {
        guard let pose else {
            self.init("No position yet")
            return
        }
        let heading = pose.planarHeading
        let degrees = Measurement(value: Double(atan2(heading.x, -heading.y)) * 180 / .pi, unit: UnitAngle.degrees)
        let x = Measurement(value: Double(pose.position.x), unit: UnitLength.meters)
        let z = Measurement(value: Double(pose.position.z), unit: UnitLength.meters)
        let style = Measurement<UnitLength>.FormatStyle(
            width: .abbreviated,
            numberFormatStyle: .number.precision(.fractionLength(1)),
        )
        let angleStyle = Measurement<UnitAngle>.FormatStyle(
            width: .narrow,
            numberFormatStyle: .number.precision(.fractionLength(0)),
        )
        self.init(
            "x \(x.formatted(style)), z \(z.formatted(style)), heading \(degrees.formatted(angleStyle))",
        )
    }
}
