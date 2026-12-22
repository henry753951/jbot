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
        locked = raw == 0 ? nil : UIInterfaceOrientationMask(rawValue: UInt(clamping: raw))
    }

    public enum Mode: Hashable {
        case automatic, portrait, landscapeLeft, landscapeRight, upsideDown

        var mask: UIInterfaceOrientationMask {
            switch self {
            case .automatic: .all
            case .portrait: .portrait
            case .landscapeLeft: .landscapeLeft
            case .landscapeRight: .landscapeRight
            case .upsideDown: .portraitUpsideDown
            }
        }
    }

    public var mode: Mode {
        get {
            switch locked {
            case .portrait: .portrait
            case .landscapeLeft: .landscapeLeft
            case .landscapeRight: .landscapeRight
            case .portraitUpsideDown: .upsideDown
            default: .automatic
            }
        }
        set {
            locked = newValue == .automatic ? nil : newValue.mask
            defaults.set(Int(locked?.rawValue ?? 0), forKey: Self.key)
            guard let scene else { return }
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: supportedOrientations))
        }
    }

    public var supportedOrientations: UIInterfaceOrientationMask {
        mode.mask
    }

    /// The app runs a single scene.
    private var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
    }
}
