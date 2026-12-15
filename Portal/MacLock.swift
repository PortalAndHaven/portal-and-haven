import AppKit
import LocalAuthentication
import Observation
import SwiftUI

// How this Mac checks that its owner is at it.
enum MacOwnerCheck: Equatable {
    case touchID
    // The Mac has no Touch ID that Portal can use. macOS asks for the password of the user.
    case password
    // macOS can check nothing, for example for a user with no password.
    case notPossible

    static var ofThisMac: MacOwnerCheck {
        #if DEBUG
        if let sample = DebugLaunch.ownerCheck {
            return sample
        }
        #endif
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            return .notPossible
        }
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil), context.biometryType == .touchID else {
            return .password
        }
        return .touchID
    }

    // The end of "Lock Portal with Touch ID" and of "Unlock with Touch ID".
    var name: String {
        switch self {
        case .touchID: "Touch ID"
        case .password, .notPossible: "your password"
        }
    }

    var icon: ImageResource? {
        self == .touchID ? .fingerprint : nil
    }

    // macOS asks for a finger or for the password of the user. It shows the reason after the name
    // of the app, as in "Portal wants to remove iPhone from MacBook Pro." of the drawing "Haven ·
    // Mac · Touch ID". So a reason starts with a verb in lowercase and has no period. True when
    // macOS can check nothing.
    static func ask(_ reason: String) async -> Bool {
        #if DEBUG
        if let sample = DebugLaunch.ownerCheck {
            try? await Task.sleep(for: .seconds(2))
            return sample == .notPossible || DebugLaunch.ownerAnswer
        }
        #endif
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            return true
        }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

// The lock of Portal for the Mac. With the setting "Lock Portal with Touch ID", Portal locks itself
// at its start, when the screen of the Mac locks and when the Mac goes to sleep. The window of
// Portal then shows the lock screen of the drawing "Lock · Mac". The connections to the Havens
// stay, so the count in the menu bar and the notifications go on.
@Observable
final class MacLock {
    private(set) var isLocked: Bool
    // True while macOS asks the user.
    private(set) var asksTheOwner = false

    @ObservationIgnored private let settings: MacSettings
    // Portal asks by itself one time after each lock, when its window is in front. A question of
    // macOS can make Portal inactive and active again. So Portal does not ask at each move to the
    // front, and the user can ask again with the button.
    @ObservationIgnored private var asksAtTheFront: Bool
    // One more for each lock. An answer to a question from before the last lock does not count.
    @ObservationIgnored private var lockCount = 0

    init(settings: MacSettings) {
        self.settings = settings
        let locks = Self.locks(settings)
        isLocked = locks
        asksAtTheFront = locks

        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")) { $0.lock() }
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked")) { $0.askAtTheFront() }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification) { $0.lock() }
        observe(NotificationCenter.default, NSApplication.didBecomeActiveNotification) { $0.askAtTheFront() }
    }

    // A Mac that cannot check its owner cannot open the lock again.
    private static func locks(_ settings: MacSettings) -> Bool {
        settings.locksPortal && MacOwnerCheck.ofThisMac != .notPossible
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ work: @escaping @MainActor (MacLock) -> Void) {
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self {
                    work(self)
                }
            }
        }
    }

    private func lock() {
        guard Self.locks(settings) else {
            return
        }
        isLocked = true
        lockCount += 1
        asksAtTheFront = true
    }

    // The button of the lock screen. False when Portal is open or when macOS asks already.
    @discardableResult
    func unlock() -> Bool {
        guard isLocked, !asksTheOwner else {
            return false
        }
        asksTheOwner = true
        let count = lockCount
        Task {
            let confirmed = await MacOwnerCheck.ask("show your sessions")
            asksTheOwner = false
            guard confirmed, count == lockCount else {
                return
            }
            isLocked = false
        }
        return true
    }

    // The window can show the lock screen while Portal is not in front. Portal then asks when it
    // comes to the front.
    func lockScreenAppeared() {
        askAtTheFront()
    }

    private func askAtTheFront() {
        guard isLocked, asksAtTheFront, NSApplication.shared.isActive, Self.mainWindowIsOnTheScreen else {
            return
        }
        if unlock() {
            asksAtTheFront = false
        }
    }

    private static var mainWindowIsOnTheScreen: Bool {
        NSApplication.shared.windows.contains { $0.identifier?.rawValue == PortalApp.mainWindow && $0.isVisible && !$0.isMiniaturized }
    }

    // The user turned the lock off after the check of macOS. A locked Portal then opens.
    func lockWasTurnedOff() {
        isLocked = false
    }
}

// The lock screen of the drawing "Lock · Mac". It fills the window.
struct LockScreen: View {
    @Environment(MacModel.self) private var mac

    var body: some View {
        let check = MacOwnerCheck.ofThisMac

        VStack(spacing: 20) {
            AppIconImage(name: "PortalIcon", size: 72)
            VStack(spacing: 6) {
                Text("Portal is locked")
                    .font(.system(size: 22, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Unlock Portal to see your sessions.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button {
                mac.lock.unlock()
            } label: {
                HStack(spacing: 8) {
                    if let icon = check.icon {
                        Icon(icon, size: 16)
                    }
                    Text("Unlock with \(check.name)")
                }
            }
            .buttonStyle(UnlockButtonStyle())
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WindowDragArea())
        .onAppear {
            mac.lock.lockScreenAppeared()
        }
    }
}

// The round purple button of the drawing "Lock · Mac".
private struct UnlockButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 22)
            .frame(height: 32)
            .background(Palette.primaryButton, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}
