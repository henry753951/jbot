import Foundation
@testable import JBotPerception
import Testing

struct ThermalFrameGateTests {
    /// Frames at 30 fps for two seconds, through a 10 fps gate.
    private func admitted(thermalState: ProcessInfo.ThermalState) -> Int {
        var gate = ThermalFrameGate(maxFPS: 10)
        let start = Date.now
        return (0 ..< 60).count { index in
            gate.admits(start.addingTimeInterval(Double(index) / 30), thermalState: thermalState)
        }
    }

    @Test func `runs at the configured rate while the phone is cool`() {
        #expect(admitted(thermalState: .nominal) == 20)
        #expect(admitted(thermalState: .fair) == 20)
    }

    @Test func `halves the rate while the phone runs hot`() {
        #expect(admitted(thermalState: .serious) == 10)
        #expect(admitted(thermalState: .critical) == 10)
    }
}
