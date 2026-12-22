import SwiftUI

public enum Spacing {
    public static let xSmall: CGFloat = 4
    public static let small: CGFloat = 8
    public static let medium: CGFloat = 12
    public static let large: CGFloat = 16
    public static let xLarge: CGFloat = 24
}

public enum Radius {
    /// Floating glass panels: HUD cards, the sidebar.
    public static let panel: CGFloat = 28
    /// Small surfaces nested inside a panel.
    public static let inset: CGFloat = 16
    /// Trailing corners of the edge-attached side panel, and the receded home
    /// card behind a sheet; close to the display's own corner radius.
    public static let screen: CGFloat = 48
}

/// Animations for state changes. Each honours Reduce Motion, so pass the
/// environment's `accessibilityReduceMotion`.
public enum Motion {
    /// Panels and overlays entering or leaving.
    public static func panel(reduceMotion: Bool) -> Animation {
        panelSettle(reduceMotion: reduceMotion, initialVelocity: 0)
    }

    /// The `panel` spring continuing a drag the user let go of. `initialVelocity`
    /// is in units of the remaining travel per second.
    public static func panelSettle(reduceMotion: Bool, initialVelocity: Double, speed: Double = 0) -> Animation {
        let flick = min(1, speed / 3)
        return reduceMotion ? .easeInOut(duration: 0.2) :
            .interpolatingSpring(
                duration: 0.45 - 0.15 * flick,
                bounce: 0,
                initialVelocity: initialVelocity,
            )
    }

    /// Selection and other small in-place changes.
    public static func selection(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.3)
    }
}

/// Ink for room maps, as opacities of the primary colour over the map, so the
/// 2D and 3D maps read alike in light and dark. The 2D device arrow uses the
/// accent; the 3D camera glyph stays neutral apart from its up mark.
public enum MapInk {
    /// Wall lines in 2D; wall and cut-out outlines in 3D.
    public static let wall = 0.8
    /// Translucent wall slabs in 3D; `wallFillReduced` with Reduce Transparency.
    public static let wallFill = 0.1
    public static let wallFillReduced = 0.3
    /// Door and window marks in 2D.
    public static let opening = 0.5
    /// Door and window panels in 3D.
    public static let doorFill = 0.22
    public static let windowFill = 0.1
    public static let object = 0.12
    public static let objectEdge = 0.3
    public static let floor = 0.05
    public static let grid = 0.06
    public static let trail = 0.45
    /// Lighter in 3D, so the trail stays under the camera glyph rather than through it.
    public static let trail3D = 0.28
    /// The 3D camera glyph's translucent faces, and its edges, drop line and floor point.
    public static let glyphFill = 0.1
    public static let glyphEdge = 0.55
}
