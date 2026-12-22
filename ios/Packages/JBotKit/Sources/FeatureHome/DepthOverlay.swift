import JBotDesign
import JBotSpatial
import SwiftUI

/// The camera's Metal pass draws the surface. Only the readout follows the slower depth feed.
struct DepthOverlay: View {
    let model: HomeModel

    var body: some View {
        let spatial = model.spatial
        if spatial.depthEnabled, let grid = spatial.depth.grid,
           spatial.tracking == .tracking || spatial.tracking == .noMap
        {
            let distance = grid.distances[grid.distances.count / 2]
            ZStack {
                Circle().stroke(.white, lineWidth: 1.3).frame(width: 14, height: 14)
                Circle().fill(.white).frame(width: 3, height: 3)
            }
            .shadow(color: .black.opacity(0.75), radius: 2)
            .overlay(alignment: .top) {
                HStack(spacing: Spacing.small) {
                    #if targetEnvironment(simulator)
                        Text("Simulated")
                    #endif
                    if distance > 0 {
                        Text("\(distance, specifier: "%.2f") m")
                    } else { Text("— m") }
                }
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .fixedSize()
                .padding(.horizontal, Spacing.small).padding(.vertical, Spacing.xSmall)
                .background(.black.opacity(0.62), in: .rect(cornerRadius: 8))
                .offset(y: 22)
            }
        }
    }
}
