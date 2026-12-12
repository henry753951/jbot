import JBotDesign
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    let orientationLock = OrientationLock()

    /// The scene-delegate replacement needs iOS 27; this still works there.
    func application(
        _: UIApplication,
        supportedInterfaceOrientationsFor _: UIWindow?,
    ) -> UIInterfaceOrientationMask {
        orientationLock.supportedOrientations
    }
}
