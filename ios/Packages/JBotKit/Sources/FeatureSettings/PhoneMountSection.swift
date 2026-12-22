import JBotContracts
import JBotSync
import SwiftUI

struct PhoneMountSection: View {
    let sync: SyncClient

    var body: some View {
        SyncedStateSection(
            "Camera position and direction",
            topic: Topics.spatialPhoneMount,
            sync: sync,
            footer: "Calibration fills these values. Measure from the robot’s turning centre. Positive values mean forward, left and turned left. Use negative values for backward, right or turned right.",
            isValid: { mount in
                mount.forwardM.isFinite && mount.leftM.isFinite && mount.yawRad.isFinite
            },
        ) { mount in
            NumberRow("Forward offset", value: mount.forwardM, unit: "m")
            NumberRow("Left offset", value: mount.leftM, unit: "m")
            NumberRow("Camera angle", value: degrees(mount.yawRad), unit: "°")
        }
    }

    /// The contract stores radians; people read and type degrees.
    private func degrees(_ radians: Binding<Float>) -> Binding<Float> {
        Binding(
            get: { radians.wrappedValue * 180 / .pi },
            set: { radians.wrappedValue = $0 * .pi / 180 },
        )
    }
}
