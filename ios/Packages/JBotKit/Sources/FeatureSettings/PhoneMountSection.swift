import JBotContracts
import JBotSync
import SwiftUI

struct PhoneMountSection: View {
    let sync: SyncClient

    var body: some View {
        SyncedStateSection(
            "Phone Mount",
            topic: Topics.spatialPhoneMount,
            sync: sync,
            footer: "Where the phone sits relative to the robot's centre of rotation. Written by calibration.",
            isValid: { mount in
                mount.forwardM.isFinite && mount.leftM.isFinite && mount.yawRad.isFinite
            },
        ) { mount in
            NumberRow("Forward", value: mount.forwardM, unit: "m")
            NumberRow("Left", value: mount.leftM, unit: "m")
            NumberRow("Yaw", value: degrees(mount.yawRad), unit: "°")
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
