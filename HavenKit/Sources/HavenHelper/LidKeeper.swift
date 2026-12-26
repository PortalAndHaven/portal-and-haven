import Foundation

// The Mac as the helper needs it. A test gives a Mac of its own.
protocol LidMac {
    // True while macOS lets nothing put the Mac to sleep: no lid, no time and no user.
    var sleepIsOff: Bool { get }
    var lidIsClosed: Bool { get }
    var isOnCharger: Bool { get }
    func setSleepOff(_ off: Bool)
    func sleepNow()
}

// Keeps a MacBook awake with its lid closed while havend asks for that.
//
// The setting of macOS for this is strong: it also stops the sleep at a low battery, and it stays
// after a restart of the Mac. So it must never stay on without havend. Each request counts for a
// short time. After that time, the helper lets the Mac go by itself.
//
// A file tells that Haven turned the setting on. The next run of the helper finds it, also after a
// restart of the Mac. Haven and Haven Dev each have a helper with a file of its own in one folder. The
// last one turns the setting off. A setting that a different program turned on has no such file, and
// the helper never turns that one off.
final class LidKeeper {
    // An update of Haven stops havend for some seconds. The Mac must stay awake in that time.
    static let leaseTime = Duration.seconds(15)

    private struct Hold {
        let end: SuspendingClock.Instant
        // Nil after a new start of the helper, until the first request.
        let hasExternalDisplay: Bool?
    }

    // Each user of the Mac has a havend. Nil is for the hold that the run before left.
    private var holds: [uid_t?: Hold] = [:]
    private let mac: any LidMac
    private let folder: URL
    private let name: String

    init(mac: any LidMac, folder: URL, name: String, now: SuspendingClock.Instant) {
        self.mac = mac
        self.folder = folder
        self.name = name
        if names.contains(name) {
            holds[nil] = Hold(end: now + Self.leaseTime, hasExternalDisplay: nil)
        }
    }

    var isHolding: Bool {
        !holds.isEmpty
    }

    func keepAwake(for user: uid_t, hasExternalDisplay: Bool, now: SuspendingClock.Instant) -> Bool {
        guard !mac.sleepIsOff || !names.isEmpty else {
            return true
        }
        // The file comes first. A stop between the two then leaves a file with no setting, and
        // that does no harm.
        guard writeTheFile() else {
            return false
        }
        holds[nil] = nil
        holds[user] = Hold(end: now + Self.leaseTime, hasExternalDisplay: hasExternalDisplay)
        if !mac.sleepIsOff {
            mac.setSleepOff(true)
        }
        return mac.sleepIsOff
    }

    func letGo(for user: uid_t, hasExternalDisplay: Bool, now: SuspendingClock.Instant) -> Bool {
        holds[nil] = nil
        holds[user] = nil
        return holds.isEmpty ? finish(hasExternalDisplay: hasExternalDisplay, now: now) : true
    }

    // The helper calls this again and again while it holds the Mac.
    func check(now: SuspendingClock.Instant) {
        let ended = holds.filter { now >= $0.value.end }
        for user in ended.keys {
            holds[user] = nil
        }
        if let last = ended.values.first, holds.isEmpty {
            _ = finish(hasExternalDisplay: last.hasExternalDisplay, now: now)
        }
    }

    // The end of the helper. False when macOS did not take the setting back.
    func stop(now: SuspendingClock.Instant) -> Bool {
        holds.removeAll()
        return finish(hasExternalDisplay: nil, now: now)
    }

    private func finish(hasExternalDisplay: Bool?, now: SuspendingClock.Instant) -> Bool {
        let names = names
        guard names.contains(name) else {
            return true
        }
        guard names == [name] else {
            removeTheFile()
            return true
        }
        mac.setSleepOff(false)
        guard !mac.sleepIsOff else {
            holds[nil] = Hold(end: now + .seconds(1), hasExternalDisplay: hasExternalDisplay)
            return false
        }
        removeTheFile()
        if mustSleepNow(hasExternalDisplay: hasExternalDisplay) {
            mac.sleepNow()
        }
        return true
    }

    // macOS looks at the lid only when it closes. So a Mac whose lid closed earlier stays awake
    // until the helper puts it to sleep. With a charger and an external display, the user works on
    // the closed Mac.
    private func mustSleepNow(hasExternalDisplay: Bool?) -> Bool {
        guard let hasExternalDisplay, mac.lidIsClosed else {
            return false
        }
        return !(hasExternalDisplay && mac.isOnCharger)
    }

    // MARK: - The files

    // The helpers that keep the Mac awake now.
    private var names: Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [])
    }

    private var file: URL {
        folder.appending(path: name, directoryHint: .notDirectory)
    }

    private func writeTheFile() -> Bool {
        guard !names.contains(name) else {
            return true
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil)
    }

    private func removeTheFile() {
        try? FileManager.default.removeItem(at: file)
    }
}
