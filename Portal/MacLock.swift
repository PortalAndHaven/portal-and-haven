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
// at its start, when the screen of the Mac locks and when the Mac goes to sleep. Each window of
// Portal then shows the lock screen of the drawings "Lock · Mac", and the panel of the menu bar shows
// no names. The connections to the Havens stay, so the count in the menu bar and the notifications
// go on. The haven tool reaches no other Mac then, unless the user allowed it.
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
    @ObservationIgnored private var workAtEachLock: [() -> Void] = []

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
        for work in workAtEachLock {
            work()
        }
    }

    // The check of the paired Havens can turn the lock on after this object was made.
    func lockAtTheStart() {
        if !isLocked {
            lock()
        }
    }

    func atEachLock(_ work: @escaping () -> Void) {
        workAtEachLock.append(work)
    }

    var letsTheToolReachOtherMacs: Bool {
        !isLocked || settings.letsTheToolReachOtherMacsWhileLocked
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
        guard isLocked, asksAtTheFront, NSApplication.shared.isActive, Self.aLockScreenIsOnTheScreen else {
            return
        }
        if unlock() {
            asksAtTheFront = false
        }
    }

    private static let windowsWithALockScreen: Set<String> = [PortalApp.mainWindow, TemplatesWindow.id, SettingsWindow.id]

    private static var aLockScreenIsOnTheScreen: Bool {
        NSApplication.shared.windows.contains { window in
            window.identifier.map { windowsWithALockScreen.contains($0.rawValue) } == true && window.isVisible && !window.isMiniaturized
        }
    }

    // The setting changes only after macOS checked the owner. Without this, a person at the open
    // Mac of the owner could turn the lock off. A locked Portal opens when its lock turns off.
    // False when the setting did not change.
    func changeTheSetting(to locks: Bool) async -> Bool {
        guard await MacOwnerCheck.ask(locks ? "turn on its lock" : "turn off its lock") else {
            return false
        }
        settings.locksPortal = locks
        if !locks {
            isLocked = false
        }
        return true
    }

    // Only "on" asks the owner, because "off" is the safe side.
    func letTheToolReachOtherMacsWhileLocked(_ allowed: Bool) async {
        if allowed {
            guard await MacOwnerCheck.ask("let the haven command reach other Macs while locked") else {
                return
            }
        }
        settings.letsTheToolReachOtherMacsWhileLocked = allowed
    }
}

// The window "Templates" or "Settings" of a locked Portal, as in the drawings "Lock · Mac · Templates
// window" and "Lock · Mac · Settings window". The title names no Haven.
struct LockedWindow: View {
    let title: String
    let height: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            WindowTitleBar(title: title)
            LockScreen()
                .padding(.bottom, 24)
        }
        .frame(height: height)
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
            .buttonStyle(RoundMainButtonStyle(sidePadding: 22))
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WindowDragArea())
        .onAppear {
            mac.lock.lockScreenAppeared()
        }
    }
}
