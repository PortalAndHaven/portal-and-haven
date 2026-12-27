import SwiftUI
import UIKit

// The setting "Screen orientation" on the iPad. An app cannot turn a window of iPadOS. It can ask iPadOS to
// keep a window that fills the screen as it is. So Portal asks for that from the moment that the user
// holds the iPad in the orientation of the setting.
//
// iPadOS asks the view controller in the front of a window. That can be a sheet, an alert or an open
// menu, and these are classes of UIKit. A "no" of an open menu already turns the window. So the answer
// is in `UIViewController` itself, and each view controller gives the same one.
enum PadOrientationLock {
    static func start() {
        guard ThisDevice.isAnIPad,
              let question = class_getInstanceMethod(UIViewController.self, #selector(getter: UIViewController.prefersInterfaceOrientationLocked))
        else {
            return
        }
        let answer: @convention(block) (UIViewController) -> Bool = { controller in
            MainActor.assumeIsolated { keepsTheOrientation(of: controller) }
        }
        method_setImplementation(question, imp_implementationWithBlock(answer))
    }

    // iPadOS asks again only on request: after a turn and after a change of the setting.
    static func askAgain() {
        for window in scenes.flatMap(\.windows) {
            var front = window.rootViewController
            while let controller = front {
                controller.setNeedsUpdateOfPrefersInterfaceOrientationLocked()
                front = controller.presentedViewController
            }
        }
    }

    private static var scenes: [UIWindowScene] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    }

    private static func keepsTheOrientation(of controller: UIViewController) -> Bool {
        // A menu or an alert that opens is in no window yet.
        let scene = controller.viewIfLoaded?.window?.windowScene ?? scenes.first { $0.activationState == .foregroundActive }
        guard let current = scene?.effectiveGeometry.interfaceOrientation else {
            return false
        }
        return switch PhoneSettings.storedScreenOrientation {
        case .automatic: false
        case .portrait: current.isPortrait
        case .landscape: current.isLandscape
        }
    }
}
