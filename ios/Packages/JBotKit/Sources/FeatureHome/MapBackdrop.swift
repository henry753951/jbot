import SwiftUI

/// Behind the full-screen map: the same soft neutral tone as the camera
/// stand-in, flatter, so the glass HUD keeps its contrast and the map reads
/// as part of home rather than a white page.
struct MapBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LinearGradient(
            colors: colorScheme == .dark ?
                [Color(white: 0.17), Color(white: 0.11)] :
                [Color(white: 0.93), Color(red: 0.86, green: 0.86, blue: 0.87)],
            startPoint: .top,
            endPoint: .bottom,
        )
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
