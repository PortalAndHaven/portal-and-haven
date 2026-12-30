import Foundation
import HavenCore
import HavenLink
import HavenWire

// What the notes need to know of one session.
struct NotedSession: Equatable {
    var id: SessionID
    // The state of the session that gives a note. Nil for each other state.
    var kind: SessionNote.Kind?
    // True while a window shows the session: a window of Portal on a device or on the Mac, or a
    // terminal with `haven attach`. A window that nobody can see does not count.
    var isShown: Bool
    var name: String?
    // The name of the program, for the notification of a session with no name.
    var program: String?
    // The name of the project of the session.
    var project: String
}

// Decides when Haven makes a note for the devices of the user and when that note goes away
// again. It does not use iCloud itself. It gives the requests for the Haven app and takes the
// answers of the app. It has no clock: each call gets the time.
//
// The rule for a new note:
// 1. A session goes to "input required" or to "done".
// 2. No window shows that session at that moment.
// 3. Haven waits 5 seconds. The first two points are still true.
// 4. The switch "Send notifications to your devices" is on.
//
// The user can lock the Mac or leave it while a window shows the session. The window then does not
// count anymore. A session that still waits for input gets its note then. A session that is done gets
// one only when nobody used the Mac since that moment: else the user was there and could see it.
//
// A note goes away when its session leaves that state, and after 24 hours. A note that iCloud
// did not get in 15 minutes goes away too.
struct NoteDesk {
    static let wait = Duration.seconds(5)
    static let lifetime = Duration.seconds(24 * 3600)
    // A note that iCloud did not get in this time is no news anymore. Haven drops it. So a
    // Haven app that starts in the morning sends no notifications of the evening before.
    static let sendLimit = Duration.seconds(15 * 60)
    // The wait before a new try after iCloud did not do a request.
    static let retryWait = Duration.seconds(30)
    // The wait before a new try on a Mac without an iCloud account.
    static let accountWait = Duration.seconds(300)
    // The time that the app has for its answer. Haven then goes on with the next request and
    // asks this one again later.
    static let answerWait = Duration.seconds(60)

    private enum Work {
        case write
        case delete
    }

    private struct Asked {
        let request: Int
        let at: ContinuousClock.Instant
        // False after the time for the answer. The app does its requests in order. So its
        // answer can still come. That answer counts until Haven asks the same thing again.
        var waitsForTheAnswer = true
    }

    private enum Content {
        case session(SessionNote)
        case sleep(SleepWarning)

        var id: UUID {
            switch self {
            case .session(let note): note.id
            case .sleep(let warning): warning.id
            }
        }

        var session: SessionID? {
            if case .session(let note) = self { note.session } else { nil }
        }
    }

    // One note that iCloud has, gets or loses.
    private struct Entry {
        let content: Content
        let madeAt: ContinuousClock.Instant
        // False when the note must go: its session left the state, or the note is too old.
        var isWanted = true
        // True after the app said that it wrote the note.
        var isWritten = false
        // True after a request to write went to the app. iCloud can then have the note, also
        // when the app gave no answer.
        var canBeInICloud = false
        var asked: (work: Work, request: Asked)?
        var notBefore: ContinuousClock.Instant?

        var work: Work? {
            if isWanted {
                return isWritten ? nil : .write
            }
            return canBeInICloud ? .delete : nil
        }

        var waitsForAnAnswer: Bool {
            asked?.request.waitsForTheAnswer ?? false
        }

        // A closed Mac waits for its warning before it sleeps. So a warning passes each other note.
        func goesBefore(_ other: Entry) -> Bool {
            let isFirst = content.session == nil
            let otherIsFirst = other.content.session == nil
            if isFirst != otherIsFirst {
                return isFirst
            }
            return (madeAt, content.id.uuidString) < (other.madeAt, other.content.id.uuidString)
        }
    }

    private var isOn: Bool
    private var hasWriter = false
    private var sessions: [SessionID: NotedSession]
    // The end of the wait of a session, for a session that can get a note.
    private var waits: [SessionID: ContinuousClock.Instant] = [:]
    // When a session went to the state that it has now. Nil for a state of before the start of Haven.
    private var changedAt: [SessionID: ContinuousClock.Instant] = [:]
    // The sessions that got a note for the state that they have now. They get no second one.
    private var noted: Set<SessionID> = []
    // The sessions that wait for their note only because the user left the Mac.
    private var leftOpen: Set<SessionID> = []
    private var entries: [UUID: Entry] = [:]
    // The note of a session that iCloud must have now.
    private var current: [SessionID: UUID] = [:]
    // The warning that iCloud must have now.
    private var sleepWarning: UUID?
    // After a new connection of the app, iCloud loses each note that Haven does not know.
    private var mustClean = false
    private var askedToClean: Asked?
    private var cleanNotBefore: ContinuousClock.Instant?
    private var lastRequest = 0

    // The sessions as they are at the start of Haven. A state that a session already has gives
    // no note: only a change to that state does.
    init(isOn: Bool, sessions: [NotedSession] = []) {
        self.isOn = isOn
        self.sessions = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    }

    // MARK: - What happens to a session

    // For a new session and for each change of a session.
    mutating func follow(_ session: NotedSession, now: ContinuousClock.Instant) {
        let before = sessions[session.id]
        sessions[session.id] = session

        guard session.kind == before?.kind else {
            leaveTheState(of: session.id)
            if session.kind != nil {
                changedAt[session.id] = now
            }
            if session.kind != nil, isOn, !session.isShown {
                waits[session.id] = now + Self.wait
            }
            return
        }
        // The user sees a session that a window shows. So such a session gets no note for the
        // state that it has now.
        if session.isShown {
            waits[session.id] = nil
        }
    }

    // The user left the Mac with this session in the window of Portal. `lastUse` is the last use of
    // that Mac.
    mutating func userLeft(_ id: SessionID, lastUse: ContinuousClock.Instant, now: ContinuousClock.Instant) {
        guard isOn, !noted.contains(id), waits[id] == nil, let session = sessions[id], !session.isShown, let changed = changedAt[id] else {
            return
        }
        guard session.kind == .needsInput || changed >= lastUse else {
            return
        }
        waits[id] = now + Self.wait
        leftOpen.insert(id)
    }

    // The window can be closed, for example while Portal is locked. So the state of the window alone
    // does not tell that the user is back.
    mutating func userIsBack(_ id: SessionID) {
        if leftOpen.remove(id) != nil {
            waits[id] = nil
        }
    }

    // For a session that ended or that is gone.
    mutating func forget(_ id: SessionID) {
        sessions[id] = nil
        leaveTheState(of: id)
    }

    // The switch "Send notifications to your devices". Off: each note goes away.
    mutating func setSwitch(_ isOn: Bool) {
        self.isOn = isOn
        guard !isOn else {
            return
        }
        for id in Array(waits.keys) + Array(current.keys) {
            leaveTheState(of: id)
        }
        sleepIsOver()
    }

    // MARK: - The sleep of the Mac

    mutating func warn(of limit: AwakeLimit, now: ContinuousClock.Instant, date: Date, haven: HavenInfo) {
        sleepIsOver()
        guard isOn else {
            return
        }
        let warning = SleepWarning(haven: haven, limit: limit, time: date)
        entries[warning.id] = Entry(content: .sleep(warning), madeAt: now)
        sleepWarning = warning.id
    }

    // A warning that did not reach iCloud before the sleep is no news after it.
    mutating func sleepIsOver() {
        if let sleepWarning {
            entries[sleepWarning]?.isWanted = false
        }
        sleepWarning = nil
    }

    // True when the Mac has nothing to wait for: iCloud has the warning, or it cannot get it soon.
    var sleepWarningIsOut: Bool {
        guard let entry = sleepWarning.flatMap({ entries[$0] }) else {
            return true
        }
        return entry.isWritten || !hasWriter || entry.notBefore != nil
    }

    private mutating func leaveTheState(of id: SessionID) {
        waits[id] = nil
        changedAt[id] = nil
        noted.remove(id)
        leftOpen.remove(id)
        if let note = current.removeValue(forKey: id) {
            entries[note]?.isWanted = false
        }
    }

    // MARK: - The Haven app

    // A Haven app that writes notes has a connection now.
    mutating func writerConnected() {
        hasWriter = true
        mustClean = true
        askedToClean = nil
        cleanNotBefore = nil
    }

    // The app is gone. A request without an answer goes to the next app again.
    mutating func writerLeft() {
        hasWriter = false
        askedToClean = nil
        cleanNotBefore = nil
        for id in entries.keys {
            entries[id]?.asked = nil
            entries[id]?.notBefore = nil
        }
    }

    mutating func take(_ answer: NoteAnswer, now: ContinuousClock.Instant, log: (String) -> Void = { _ in }) {
        let retry = now + (answer.result == .noAccount ? Self.accountWait : Self.retryWait)
        if answer.result == .failed {
            log("iCloud did not do a request for a notification: \(answer.reason ?? "no reason given")")
        }

        if askedToClean?.request == answer.request {
            askedToClean = nil
            mustClean = answer.result != .deleted
            cleanNotBefore = mustClean ? retry : nil
            return
        }
        // No request has this number when Haven asked the same thing again in the meantime, and
        // when the note is gone.
        guard let (id, entry) = entries.first(where: { $0.value.asked?.request.request == answer.request }), let asked = entry.asked else {
            return
        }

        entries[id]?.asked = nil
        switch (asked.work, answer.result) {
        case (.write, .written):
            entries[id]?.isWritten = true
        case (.delete, .deleted):
            entries[id] = nil
        default:
            entries[id]?.notBefore = retry
        }
    }

    // What the Haven app must do next. The loop of the daemon calls this in each turn. `date` is
    // the time for a new note. `haven` is the Haven as it is now.
    //
    // Haven asks one thing at a time. The app does its requests one after the other. iCloud can
    // use most of the answer time for one of them. A request that waits in the app behind a
    // different one would lose its answer time there.
    mutating func request(now: ContinuousClock.Instant, date: Date, haven: HavenInfo) -> NoteRequest? {
        makeTheNotesThatAreDue(now: now, date: date, haven: haven)
        removeWhatIsOver(now: now)
        guard canAsk else {
            return nil
        }

        if mustClean, cleanNotBefore.map({ now >= $0 }) ?? true {
            let asked = Asked(request: nextNumber(), at: now)
            askedToClean = asked
            cleanNotBefore = nil
            // A note that is still on its way to iCloud stays too.
            let kept = entries.values.filter(\.isWanted).map(\.content.id).sorted { $0.uuidString < $1.uuidString }
            return .keepOnly(request: asked.request, kept)
        }

        let inOrder = entries.values.sorted { $0.goesBefore($1) }
        let next = inOrder.first { $0.work != nil && $0.notBefore.map({ now >= $0 }) ?? true }
        guard let next, let work = next.work else {
            return nil
        }
        let asked = Asked(request: nextNumber(), at: now)
        let id = next.content.id
        entries[id]?.asked = (work, asked)
        entries[id]?.notBefore = nil
        switch work {
        case .write:
            entries[id]?.canBeInICloud = true
            return switch next.content {
            case .session(let note): .write(request: asked.request, note)
            case .sleep(let warning): .write(request: asked.request, warning)
            }
        case .delete:
            return .delete(request: asked.request, id)
        }
    }

    // False while a request waits for its answer. The next request starts at that answer or at
    // the end of its time.
    private var canAsk: Bool {
        hasWriter && askedToClean?.waitsForTheAnswer != true && !entries.values.contains(where: \.waitsForAnAnswer)
    }

    // The next moment when the loop must call `request`, also when nothing else happens.
    var nextDeadline: ContinuousClock.Instant? {
        let mayAsk = canAsk
        var moments = Array(waits.values)
        for entry in entries.values {
            if entry.isWanted, entry.isWritten {
                moments.append(entry.madeAt + Self.lifetime)
            }
            if let asked = entry.asked?.request, asked.waitsForTheAnswer {
                moments.append(asked.at + Self.answerWait)
                continue
            }
            if entry.isWanted, !entry.isWritten {
                moments.append(entry.madeAt + Self.sendLimit)
            }
            if !entry.isWanted {
                moments.append(entry.madeAt + Self.lifetime * 2)
            }
            if mayAsk, entry.work != nil, let notBefore = entry.notBefore {
                moments.append(notBefore)
            }
        }
        if let askedToClean, askedToClean.waitsForTheAnswer {
            moments.append(askedToClean.at + Self.answerWait)
        } else if mayAsk, mustClean, let cleanNotBefore {
            moments.append(cleanNotBefore)
        }
        return moments.min()
    }

    // MARK: - Time

    private mutating func makeTheNotesThatAreDue(now: ContinuousClock.Instant, date: Date, haven: HavenInfo) {
        let due = waits.filter { now >= $0.value }.keys.sorted { $0.rawValue < $1.rawValue }
        for id in due {
            waits[id] = nil
            guard let session = sessions[id], let kind = session.kind else {
                continue
            }
            let note = SessionNote(haven: haven, session: id, sessionName: session.name, program: session.program, project: session.project, kind: kind, time: date)
            entries[note.id] = Entry(content: .session(note), madeAt: now)
            current[id] = note.id
            noted.insert(id)
            leftOpen.remove(id)
        }
    }

    private mutating func removeWhatIsOver(now: ContinuousClock.Instant) {
        if let asked = askedToClean, asked.waitsForTheAnswer, now >= asked.at + Self.answerWait {
            askedToClean?.waitsForTheAnswer = false
            cleanNotBefore = now + Self.retryWait
        }

        for (id, old) in entries {
            var entry = old
            if let asked = entry.asked?.request, asked.waitsForTheAnswer, now >= asked.at + Self.answerWait {
                entry.asked?.request.waitsForTheAnswer = false
                entry.notBefore = now + Self.retryWait
            }
            // A note waits while the Haven app does not run and while iCloud fails. An open
            // request gets its answer first, because that answer can say that iCloud has the note.
            let isTooOld = now >= entry.madeAt + Self.lifetime
            let waitedTooLong = !entry.isWritten && !entry.waitsForAnAnswer && now >= entry.madeAt + Self.sendLimit
            // The session can stay in its state for longer. It gets no second note for that state.
            if entry.isWanted, isTooOld || waitedTooLong {
                entry.isWanted = false
                if let session = entry.content.session, current[session] == id {
                    current[session] = nil
                }
            }
            entries[id] = entry
        }

        // A note that never went to the app is in no place. A note that iCloud did not delete in
        // a day stays there until the next connection of the app, which cleans iCloud.
        entries = entries.filter { _, entry in
            if entry.isWanted || entry.waitsForAnAnswer {
                return true
            }
            return entry.canBeInICloud && now < entry.madeAt + Self.lifetime * 2
        }
    }

    private mutating func nextNumber() -> Int {
        lastRequest += 1
        return lastRequest
    }
}
