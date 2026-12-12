import SwiftUI

public extension View {
    /// Hides the HUD's glass controls inside this view, e.g. while a glass panel
    /// covers it, so glass never refracts glass.
    func hudChromeHidden(_ hidden: Bool) -> some View {
        environment(\.hudChromeHidden, hidden)
    }

    /// Marks plain content (text, not a JBotDesign glass control) as part of
    /// the HUD, so it hides along with the glass controls.
    func hudChrome() -> some View {
        modifier(HUDChrome())
    }
}

extension EnvironmentValues {
    @Entry var hudChromeHidden = false
}

/// Shared behaviour of the controls floating over the camera or map.
struct HUDChrome: ViewModifier {
    @Environment(\.hudChromeHidden) private var isHidden
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(isHidden ? 0 : 1)
            .allowsHitTesting(!isHidden)
            .accessibilityHidden(isHidden)
            .animation(Motion.selection(reduceMotion: reduceMotion), value: isHidden)
    }
}
