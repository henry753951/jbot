import Observation
import UIKit

/// Whether the interface follows the device or stays in one orientation, which
/// matters while the phone rides on the robot. The app delegate reports
/// `supportedOrientations` to UIKit; the choice persists across launches.
@MainActor
@Observable
public final class OrientationLock {
    /// The orientation held while locked, nil while following the device.
    private var locked: UIInterfaceOrientationMask?
    private let defaults: UserDefaults
    private static let key = "interface.lockedOrientations"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let raw = defaults.integer(forKey: Self.key)
        locked = raw == 0 ? nil : UIInterfaceOrientationMask(rawValue: UInt(raw))
    }

    public var isLocked: Bool {
        get { locked != nil }
        set { newValue ? lockToCurrent() : unlock() }
    }

    public var supportedOrientations: UIInterfaceOrientationMask {
        locked ?? .all
    }

    private func lockToCurrent() {
        guard let scene else { return }
        locked = switch scene.effectiveGeometry.interfaceOrientation {
        case .portraitUpsideDown: .portraitUpsideDown
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        case .portrait, .unknown: .portrait
        @unknown default: .portrait
        }
        apply(to: scene)
    }

    private func unlock() {
        locked = nil
        if let scene { apply(to: scene) }
    }

    private func apply(to scene: UIWindowScene) {
        defaults.set(Int(locked?.rawValue ?? 0), forKey: Self.key)
        for window in scene.windows {
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: supportedOrientations))
    }

    /// The app runs a single scene.
    private var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
    }
}
