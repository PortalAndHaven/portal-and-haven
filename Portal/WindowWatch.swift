import AppKit
import CoreGraphics
import HavenClient
import HavenCore
import Observation

// Tells each Haven of the user when nobody can see the window of Portal: the user locked the Mac,
// its screen is off, or nobody used the Mac for a while. Haven then sends the notifications of the
// session in the window to the iPhone and the iPad. See `WatchedMac` for the rule.
final class WindowWatch {
    static let shared = WindowWatch()

    private var mac: MacModel?
    private var watched = WatchedMac()
    private var wakeUp: Task<Void, Never>?

    func follow(_ mac: MacModel) {
        self.mac = mac

        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.isLocked = true }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.isLocked = false }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.screensAreOff = true }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.screensAreOff = false }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.showsAnotherUser = true }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.showsAnotherUser = false }

        watch()
        look()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping @MainActor (inout WatchedMac) -> Void) {
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else {
                    return
                }
                change(&self.watched)
                self.look()
            }
        }
    }

    // The user can also open a different session from far, with the haven tool.
    private func watch() {
        guard let mac else {
            return
        }
        withObservationTracking {
            _ = mac.shownRow
            for slot in mac.ownSlots {
                _ = mac.portal(slot)?.hasWindow
            }
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.look()
                self?.watch()
            }
        }
    }

    private func look() {
        wakeUp?.cancel()
        guard let mac else {
            return
        }
        let unusedFor = Self.secondsSinceTheLastUse
        let shown = watched.isUnwatched(unusedFor: unusedFor) ? mac.shownRow : nil
        for slot in mac.ownSlots {
            guard let portal = mac.portal(slot) else {
                continue
            }
            let sessions = portal.hasWindow && shown?.haven == slot ? [shown?.session].compactMap { $0 } : []
            portal.connection.setUnwatchedWindows(sessions, unusedFor: unusedFor)
        }
        guard let next = watched.nextLook(unusedFor: unusedFor) else {
            return
        }
        wakeUp = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next), tolerance: .seconds(1))
            guard !Task.isCancelled else {
                return
            }
            self?.look()
        }
    }

    // A key, a click, a move of the mouse or a scroll in any app. It needs no permission of the user.
    private static var secondsSinceTheLastUse: TimeInterval {
        let anyUse = CGEventType(rawValue: UInt32.max) ?? .null
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyUse)
    }
}
