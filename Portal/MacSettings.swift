import Foundation
import HavenClient
import HavenCrashReports
import HavenLink
import Observation

// The settings of Portal for the Mac that the settings window shows. They apply to this Mac only.
@Observable
final class MacSettings {
    static let shared = MacSettings()

    // The two keys of the notifications are older than the settings window. A user keeps the
    // choice of an earlier build.
    private enum Key {
        static let needsInput = "notifiesWhenASessionNeedsInput"
        static let done = "notifiesWhenASessionIsDone"
        static let locksPortal = "locksPortal"
        static let letsTheToolReachOtherMacsWhileLocked = "letsTheToolReachOtherMacsWhileLocked"
        static let newSessionChoice = "newSessionChoice"
        static let knowsAboutCrashReports = "knowsAboutCrashReports"
    }

    // The setting "New session". Nil for "Ask every time".
    var newSessionChoice: NewSessionChoice? {
        didSet {
            UserDefaults.standard.set(newSessionChoice.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.newSessionChoice)
        }
    }

    var notifiesWhenASessionNeedsInput: Bool {
        didSet {
            UserDefaults.standard.set(notifiesWhenASessionNeedsInput, forKey: Key.needsInput)
        }
    }

    var notifiesWhenASessionIsDone: Bool {
        didSet {
            UserDefaults.standard.set(notifiesWhenASessionIsDone, forKey: Key.done)
        }
    }

    // The second line of a notification starts with the name of the Haven.
    var namesTheHaven: Bool {
        didSet {
            NoteDeviceSettings.setNamesTheHaven(namesTheHaven, in: .standard)
        }
    }

    // The setting "Lock Portal with Touch ID". See `MacLock`.
    var locksPortal: Bool {
        didSet {
            UserDefaults.standard.set(locksPortal, forKey: Key.locksPortal)
        }
    }

    // The setting "Let the haven command reach other Macs while locked". `PortalSettings` does not have
    // it, so the haven tool cannot give itself this access.
    var letsTheToolReachOtherMacsWhileLocked: Bool {
        didSet {
            UserDefaults.standard.set(letsTheToolReachOtherMacsWhileLocked, forKey: Key.letsTheToolReachOtherMacsWhileLocked)
        }
    }

    // The setting "Send crash reports". The change applies at once.
    var sendsCrashReports: Bool {
        didSet {
            UserDefaults.standard.set(sendsCrashReports, forKey: CrashReports.setting)
            CrashReports.apply(app: .portalForMac, process: "app", isOn: sendsCrashReports)
        }
    }

    // True after the user saw that Portal sends crash reports: on the first start, or in the box of the
    // screen Overview.
    var knowsAboutCrashReports: Bool {
        didSet {
            UserDefaults.standard.set(knowsAboutCrashReports, forKey: Key.knowsAboutCrashReports)
        }
    }

    // A user without a value gets the standard of the designs: Portal asks for each new session, a
    // notification for "needs input", none for "done", no name of the Haven, the lock on, no other Macs
    // for the haven tool while locked, and crash reports.
    private init() {
        let defaults = UserDefaults.standard
        newSessionChoice = defaults.data(forKey: Key.newSessionChoice).flatMap { try? JSONDecoder().decode(NewSessionChoice.self, from: $0) }
        notifiesWhenASessionNeedsInput = defaults.object(forKey: Key.needsInput) as? Bool ?? NoteWishes.standard.needsInput
        notifiesWhenASessionIsDone = defaults.object(forKey: Key.done) as? Bool ?? NoteWishes.standard.done
        namesTheHaven = NoteDeviceSettings.namesTheHaven(in: .standard)
        locksPortal = defaults.object(forKey: Key.locksPortal) as? Bool ?? true
        letsTheToolReachOtherMacsWhileLocked = defaults.bool(forKey: Key.letsTheToolReachOtherMacsWhileLocked)
        sendsCrashReports = CrashReports.isOn(for: .portalForMac, in: defaults)
        let choseBefore = defaults.object(forKey: CrashReports.setting) != nil
        knowsAboutCrashReports = defaults.bool(forKey: Key.knowsAboutCrashReports) || choseBefore
    }

    var wishes: NoteWishes {
        NoteWishes(needsInput: notifiesWhenASessionNeedsInput, done: notifiesWhenASessionIsDone)
    }
}
