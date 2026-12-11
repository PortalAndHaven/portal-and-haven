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

    @ObservationIgnored private let settings: PhoneSettings
    @ObservationIgnored private let model: PhoneModel
    // The window of the lock screen. It lies over each screen, sheet and question of Portal. A
    // view in the window of Portal lies below a sheet.
    @ObservationIgnored private var cover: UIWindow?
    // True until Portal asked for the unlock by itself, one time after each move to the front.
    // The question of iOS makes the app inactive and active again. That must not ask again.
    @ObservationIgnored private var asksAtTheFront: Bool
    @ObservationIgnored private var asksTheOwner = false
    // One more for each move to the background. Portal locks itself again at that move. So an
    // answer of iOS to a question from before the move does not count.
    @ObservationIgnored private var backgroundCount = 0

    init(settings: PhoneSettings, model: PhoneModel) {
        self.settings = settings
        self.model = model
        let locks = Self.locks(settings, model)
        isLocked = locks
        asksAtTheFront = locks
        // Without the lock, the connections start with the app. The first screen then shows
        // each Haven with its sessions or with "Connecting…".
        if !locks {
            model.setInUse(true)
        }

        observe(UIScene.willConnectNotification) { lock, scene in
            if lock.isLocked {
                lock.showCover(in: scene)
            }
        }
        observe(UIApplication.didEnterBackgroundNotification) { lock, _ in lock.wentToTheBackground() }
        observe(UIApplication.willEnterForegroundNotification) { lock, _ in lock.comesToTheFront() }
        observe(UIApplication.didBecomeActiveNotification) { lock, _ in lock.becameActive() }
    }

    // Without a paired Haven, Portal has nothing to lock. An iPhone without a passcode cannot
    // check its owner. A lock would then never open.
    private static func locks(_ settings: PhoneSettings, _ model: PhoneModel) -> Bool {
        settings.locksPortal && !model.havens.isEmpty && OwnerCheck.ofThisIPhone != .notPossible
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
            hideCover()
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

    // The cover also shows without the lock. The picture of iOS for the app switcher then has
    // no text of a session.
    private func wentToTheBackground() {
        backgroundCount += 1
        if Self.locks(settings, model) {
            isLocked = true
        }
        showCover()
        model.setInUse(false)
    }

    private func comesToTheFront() {
        guard isLocked else {
            hideCover()
            return
        }
        asksAtTheFront = true
    }

    // A question of iOS makes the app inactive for a moment. The question about the local
    // network is an example. So only the background stops the connections. Each move to the
    // active state starts them.
    private func becameActive() {
        guard isLocked else {
            model.setInUse(true)
            return
        }
        showCover()
        askAtTheFront()
    }

    // The cover is the key window. The window of Portal then has no keyboard. A key of a
    // hardware keyboard reaches no session and no shortcut of Portal. At the start of the app,
    // the window of Portal becomes the key window after the cover. So each call makes the
    // cover the key window again.
    private func showCover(in newScene: UIWindowScene? = nil) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // iOS can give the app a new scene. A cover in the old scene then covers nothing.
        if let cover, let scene = cover.windowScene, scenes.contains(scene), newScene == nil || newScene === scene {
            cover.makeKey()
            return
        }
        cover?.isHidden = true
        cover = nil
        guard let scene = newScene ?? scenes.first else {
            return
        }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: LockScreen(lock: self))
        // VoiceOver must not read the screens of Portal below the cover.
        window.accessibilityViewIsModal = true
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        cover = window
    }

    private func hideCover() {
        guard let window = cover else {
            return
        }
        cover = nil
        window.isHidden = true
        window.windowScene?.windows.first { $0 !== window && !$0.isHidden }?.makeKey()
    }
}

// The lock screen, as in the design "Lock · iPhone". The same screen covers Portal in the app
// switcher of iOS. Without the lock, it then shows the icon only.
struct LockScreen: View {
    let lock: AppLock
    @Environment(\.isOnItsSide) private var isOnItsSide

    var body: some View {
        let check = OwnerCheck.ofThisIPhone

        VStack(spacing: 26) {
            AppIconImage(name: "PortalIcon", size: 88)
            if lock.isLocked {
                VStack(spacing: 6) {
                    Text("Portal is locked")
                        .font(.system(size: 26, weight: .bold))
                    Text("Unlock Portal to see your sessions.")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                MainButton(title: "Unlock with \(check.name)", icon: check.icon, iconSize: 19) {
                    lock.unlock()
                }
            }
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 32)
        // The design puts the content 30 points above the center of an upright screen. A screen
        // on its side has no room for that.
        .padding(.bottom, isOnItsSide ? 0 : 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.listBackground)
        .designTextColors()
    }
}
