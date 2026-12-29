import LocalAuthentication
import Observation
import SwiftUI
import UIKit

// How this iPhone can check that its owner holds it.
enum OwnerCheck: Equatable {
    case faceID
    case touchID
    // The iPhone has a passcode. It has no Face ID or Touch ID that Portal can use.
    case passcode
    // The iPhone has no passcode. So nothing can check its owner.
    case notPossible

    enum Answer {
        case confirmed
        case refused
        case notPossible
    }

    static var ofThisIPhone: OwnerCheck {
        #if DEBUG
        if let sample = DebugLaunch.ownerCheck {
            return sample
        }
        #endif
        let context = LAContext()
        guard hasPasscode(context) else {
            return .notPossible
        }
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            return .passcode
        }
        return switch context.biometryType {
        case .faceID: .faceID
        case .touchID: .touchID
        default: .passcode
        }
    }

    // The name in a text, as in "Lock with Face ID".
    var name: String {
        switch self {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .passcode, .notPossible: "passcode"
        }
    }

    var icon: ImageResource? {
        switch self {
        case .faceID: .scanFace
        case .touchID: .fingerprint
        case .passcode, .notPossible: nil
        }
    }

    // iOS asks for the face or the finger of the owner. After a face or a finger that iOS does
    // not know, it asks for the passcode. iOS shows the reason with Touch ID and with the passcode.
    static func ask(_ reason: String) async -> Answer {
        #if DEBUG
        if let sample = DebugLaunch.ownerCheck {
            try? await Task.sleep(for: .seconds(2))
            return sample == .notPossible ? .notPossible : DebugLaunch.ownerAnswer
        }
        #endif
        let context = LAContext()
        guard hasPasscode(context) else {
            return .notPossible
        }
        let confirmed = await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { confirmed, _ in
                continuation.resume(returning: confirmed)
            }
        }
        return confirmed ? .confirmed : .refused
    }

    // False only when iOS says that the iPhone has no passcode. iOS can refuse a check for a
    // different reason. That must not open the lock. The check itself then gives a no.
    private static func hasPasscode(_ context: LAContext) -> Bool {
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            return true
        }
        return error?.domain != LAErrorDomain || error?.code != LAError.Code.passcodeNotSet.rawValue
    }
}

// The lock of Portal. With the setting "Lock with Face ID", Portal locks itself at its start and
// each time it goes to the background. A locked Portal shows the lock screen and has no
// connection to a Haven.
@Observable
final class AppLock {
    private(set) var isLocked: Bool

    @ObservationIgnored private let model: PhoneModel
    // The windows of the lock screen: one for each window of Portal, because the iPad can show more
    // of them. A cover lies over each screen, sheet and question of its window. A view in the
    // window itself lies below a sheet.
    @ObservationIgnored private var covers: [UIWindow] = []
    // True until Portal asked for the unlock by itself, one time after each move to the front.
    // The question of iOS makes the app inactive and active again. That must not ask again.
    @ObservationIgnored private var asksAtTheFront: Bool
    @ObservationIgnored private var asksTheOwner = false
    // One more for each move to the background. Portal locks itself again at that move. So an
    // answer of iOS to a question from before the move does not count.
    @ObservationIgnored private var backgroundCount = 0
    // True after Portal was in the background with the lock turned off in the demo, while the user has
    // it on. The Havens of the user then need the lock when the demo ends.
    @ObservationIgnored private var locksAfterTheDemo = false

    init(model: PhoneModel) {
        self.model = model
        let locks = Self.locks(model)
        isLocked = locks
        asksAtTheFront = locks
        // Without the lock, the connections start with the app. The first screen then shows
        // each Haven with its sessions or with "Connecting…".
        if !locks {
            model.setInUse(true)
        }
        model.onDemoEnd = { [weak self] in self?.demoEnded() }

        observe(UIScene.willConnectNotification) { lock, scene in lock.coverWhileLocked(scene) }
        observe(UIScene.didActivateNotification) { lock, scene in lock.coverWhileLocked(scene) }
        observe(UIScene.didEnterBackgroundNotification) { lock, scene in lock.cover(scene) }
        observe(UIScene.willEnterForegroundNotification) { lock, scene in lock.uncoverWhileOpen(scene) }
        observe(UIScene.didDisconnectNotification) { lock, scene in lock.uncover(scene) }
        observe(UIApplication.didEnterBackgroundNotification) { lock, _ in lock.wentToTheBackground() }
        observe(UIApplication.willEnterForegroundNotification) { lock, _ in lock.comesToTheFront() }
        observe(UIApplication.didBecomeActiveNotification) { lock, _ in lock.becameActive() }
    }

    private static var scenes: [UIWindowScene] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    }

    // Without a paired Haven, Portal has nothing to lock. An iPhone without a passcode cannot
    // check its owner. A lock would then never open.
    private static func locks(_ model: PhoneModel) -> Bool {
        model.settings.locksPortal && !model.havens.isEmpty && OwnerCheck.ofThisIPhone != .notPossible
    }

    // iOS posts these notifications on the main thread. Without a queue, the work runs before
    // the post returns. iOS takes its picture of the app for the app switcher directly after
    // the move to the background. The cover must be there before that. The work gets the scene
    // of a notification about a scene.
    private func observe(_ name: Notification.Name, _ work: @escaping @MainActor (AppLock, UIWindowScene?) -> Void) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
            let scene = notification.object as? UIWindowScene
            MainActor.assumeIsolated {
                if let self {
                    work(self, scene)
                }
            }
        }
    }

    // The button of the lock screen. Portal also asks by itself when it comes to the front.
    // False when Portal is open or when an earlier question of iOS has no answer yet.
    @discardableResult
    func unlock() -> Bool {
        guard isLocked, !asksTheOwner else {
            return false
        }
        asksTheOwner = true
        let count = backgroundCount
        Task {
            let answer = await OwnerCheck.ask("Unlock Portal to see your sessions.")
            asksTheOwner = false
            guard count == backgroundCount else {
                askAtTheFront()
                return
            }
            // An iPhone that has no passcode anymore cannot check its owner. Portal then opens.
            guard answer != .refused else {
                return
            }
            isLocked = false
            locksAfterTheDemo = false
            // The cover of a window in the background stays for the picture of iOS.
            Self.scenes.filter { $0.activationState != .background }.forEach(uncover)
            model.setInUse(true)
        }
        return true
    }

    // A question from before the last move to the background can still be open when the user
    // comes back. Portal then asks after the answer to that question.
    private func askAtTheFront() {
        guard asksAtTheFront, UIApplication.shared.applicationState == .active else {
            return
        }
        if unlock() {
            asksAtTheFront = false
        }
    }

    // Portal is in the background when its last window is there.
    private func wentToTheBackground() {
        backgroundCount += 1
        if Self.locks(model) {
            isLocked = true
        } else if model.locksThePairedHavens {
            locksAfterTheDemo = true
        }
        Self.scenes.forEach(cover)
        // A cover from before the lock shows the icon only. The picture of iOS needs the lock screen.
        covers.forEach { $0.layoutIfNeeded() }
        model.setInUse(false)
    }

    private func demoEnded() {
        guard locksAfterTheDemo else {
            return
        }
        locksAfterTheDemo = false
        guard Self.locks(model) else {
            return
        }
        isLocked = true
        asksAtTheFront = true
        Self.scenes.forEach(cover)
        model.setInUse(false)
        askAtTheFront()
    }

    private func comesToTheFront() {
        if isLocked {
            asksAtTheFront = true
        }
    }

    // A question of iOS makes the app inactive for a moment. The question about the local
    // network is an example. So only the background stops the connections. Each move to the
    // active state starts them.
    private func becameActive() {
        guard isLocked else {
            model.setInUse(true)
            return
        }
        Self.scenes.forEach(cover)
        askAtTheFront()
    }

    private func coverWhileLocked(_ scene: UIWindowScene?) {
        if isLocked {
            cover(scene)
        }
    }

    private func uncoverWhileOpen(_ scene: UIWindowScene?) {
        if !isLocked {
            uncover(scene)
        }
    }

    // A window in the background also gets a cover without the lock. The picture of iOS for the
    // app switcher then has no text of a session.
    //
    // The cover is the key window. The window of Portal then has no keyboard. A key of a
    // hardware keyboard reaches no session and no shortcut of Portal. At the start of the app,
    // the window of Portal becomes the key window after the cover. So each call makes the
    // cover the key window again.
    private func cover(_ scene: UIWindowScene?) {
        guard let scene else {
            return
        }
        if let cover = covers.first(where: { $0.windowScene === scene }) {
            cover.makeKey()
            return
        }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: LockScreen(lock: self))
        // VoiceOver must not read the screens of Portal below the cover.
        window.accessibilityViewIsModal = true
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        covers.append(window)
    }

    private func uncover(_ scene: UIWindowScene?) {
        guard let scene, let index = covers.firstIndex(where: { $0.windowScene === scene }) else {
            return
        }
        let window = covers.remove(at: index)
        window.isHidden = true
        scene.windows.first { $0 !== window && !$0.isHidden }?.makeKey()
    }
}

// The lock screen, as in the designs "Lock · iPhone" and "Lock · iPad". The same screen covers
// Portal in the app switcher of iOS. Without the lock, it then shows the icon only.
struct LockScreen: View {
    let lock: AppLock
    @Environment(\.isOnItsSide) private var isOnItsSide
    @Environment(\.isAWideWindowOfTheIPad) private var isLarge

    var body: some View {
        let check = OwnerCheck.ofThisIPhone

        VStack(spacing: isLarge ? 28 : 26) {
            AppIconImage(name: "PortalIcon", size: isLarge ? 96 : 88)
            if lock.isLocked {
                VStack(spacing: 6) {
                    Text("Portal is locked")
                        .font(.system(size: isLarge ? 30 : 26, weight: .bold))
                    Text("Unlock Portal to see your sessions.")
                        .font(.system(size: isLarge ? 17 : 16))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                MainButton(title: "Unlock with \(check.name)", icon: check.icon, iconSize: isLarge ? 20 : 19, isLarge: isLarge) {
                    lock.unlock()
                }
            }
        }
        .frame(maxWidth: isLarge ? 360 : 520)
        .padding(.horizontal, 32)
        // The design puts the content 30 points above the center of an upright iPhone. A screen on
        // its side has no room for that, and on the iPad the content is in the center.
        .padding(.bottom, isOnItsSide || isLarge ? 0 : 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.listBackground)
        .designTextColors()
    }
}
