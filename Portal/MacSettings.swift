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
            theLockWasChosenNow = true
            proveTheChoicesOfTheLock()
        }
    }

    // The setting "Let the haven command reach other Macs while locked". `PortalSettings` does not have
    // it, so the haven tool cannot give itself this access.
    var letsTheToolReachOtherMacsWhileLocked: Bool {
        didSet {
            UserDefaults.standard.set(letsTheToolReachOtherMacsWhileLocked, forKey: Key.letsTheToolReachOtherMacsWhileLocked)
            theLockWasChosenNow = true
            proveTheChoicesOfTheLock()
        }
    }

    // The paired Havens whose proof counted at the start.
    @ObservationIgnored private var provenHavens: Set<UUID> = []
    // True after a change of one of the two choices since the start. Only Portal itself can do that.
    @ObservationIgnored private var theLockWasChosenNow = false

    // A program can change the list of the Havens too, also between two reads of it. So each Haven that
    // Portal really uses must have a proof.
    func checkTheLock(for havens: [UUID]) {
        if !theLockWasChosenNow, !provenHavens.isSuperset(of: havens) {
            useTheSafeLock()
        }
    }

    // Without a paired Haven at the start, there was no proof to check. So the first other Mac turns the
    // lock on again, unless the user chose just now. A later Haven gets a proof of the choices that count.
    func pairedWithANewHaven() {
        if !theLockWasChosenNow, provenHavens.isEmpty {
            useTheSafeLock()
        }
        proveTheChoicesOfTheLock()
    }

    private func useTheSafeLock() {
        if !locksPortal {
            locksPortal = true
        }
        if letsTheToolReachOtherMacsWhileLocked {
            letsTheToolReachOtherMacsWhileLocked = false
        }
    }

    // Each paired Haven needs its own proof.
    private func proveTheChoicesOfTheLock() {
        var choices: Set<LockProofs.Choice> = []
        if !locksPortal {
            choices.insert(.lockIsOff)
        }
        if letsTheToolReachOtherMacsWhileLocked {
            choices.insert(.toolReachesOtherMacsWhileLocked)
        }
        LockProofStore.save(LockProofs(of: choices, with: Self.keysOfThePairedHavens() ?? [:]))
    }

    // Nil while macOS does not give a key.
    private static func keysOfThePairedHavens() -> LockProofs.Keys? {
        var keys: LockProofs.Keys = [:]
        for haven in PairedHavenStore().load() {
            switch HavenKeys.stored(for: haven.id) {
            case .found(let found): keys[haven.id] = found.device
            case .missing: continue
            case .notAvailable: return nil
            }
        }
        return keys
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
    // for the haven tool while locked, and crash reports. The two choices of the lock also need their proof:
    // see `LockProofs`.
    private init() {
        let defaults = UserDefaults.standard
        let keys = Self.keysOfThePairedHavens()
        let proofs = LockProofStore.load()
        provenHavens = Set((keys ?? [:]).keys)
        let isProven = { (choice: LockProofs.Choice) in keys.map { proofs.prove(choice, with: $0) } ?? false }
        newSessionChoice = defaults.data(forKey: Key.newSessionChoice).flatMap { try? JSONDecoder().decode(NewSessionChoice.self, from: $0) }
        notifiesWhenASessionNeedsInput = defaults.object(forKey: Key.needsInput) as? Bool ?? NoteWishes.standard.needsInput
        notifiesWhenASessionIsDone = defaults.object(forKey: Key.done) as? Bool ?? NoteWishes.standard.done
        namesTheHaven = NoteDeviceSettings.namesTheHaven(in: .standard)
        locksPortal = defaults.object(forKey: Key.locksPortal) as? Bool ?? true || !isProven(.lockIsOff)
        letsTheToolReachOtherMacsWhileLocked = defaults.bool(forKey: Key.letsTheToolReachOtherMacsWhileLocked) && isProven(.toolReachesOtherMacsWhileLocked)
        sendsCrashReports = CrashReports.isOn(for: .portalForMac, in: defaults)
        let choseBefore = defaults.object(forKey: CrashReports.setting) != nil
        knowsAboutCrashReports = defaults.bool(forKey: Key.knowsAboutCrashReports) || choseBefore
    }

    var wishes: NoteWishes {
        NoteWishes(needsInput: notifiesWhenASessionNeedsInput, done: notifiesWhenASessionIsDone)
    }
}
