import HavenLink
import HavenScreen
import HavenWire

// What the terminal signals of the program of a session say that it does. Each program can send
// these signals, so this needs no setup for one program. The keeper never reads the screen for it.
struct SignalActivity: Equatable {
    // Who was in the foreground of the terminal when the keeper read a signal.
    enum Sender: Equatable {
        // The program of the session, when that program is not the shell of the user. It is an AI
        // tool or a command. The session ends when it ends, or the shell of the user takes its
        // place.
        case sessionProgram
        // A program that the shell of the session started, with its process group.
        case job(Int32)
        // The shell of the session itself. A program that ended directly after its signal also
        // shows as the shell, because the keeper reads the signal after the end.
        case shell
    }

    // A shell rings the bell when the user types something that it does not accept. Such a bell
    // is an answer to a key and no call for the user.
    static let bellAfterAKey = Duration.seconds(1)

    private(set) var activity: SessionActivity?
    // The text of the notification that made the program call for the user.
    private(set) var text: String?

    // What the program did before it called for the user. An answer of the user gives it back.
    private var activityBeforeTheCall: SessionActivity?
    private var lastKey: ContinuousClock.Instant?
    // True when the last key was Escape or Ctrl+C at a question, with no new status after it.
    private var cancelledBefore = false
    // The program that showed the progress. Its work and its end are the activity of the session
    // only while it is there.
    private var worker: Sender?
    // What the worker tells about itself, when it knows the program status of the terminal.
    private var records = ProgramRecords()

    // True while a program told that it waits for the user, and not only rang the bell.
    var programAsks: Bool {
        records.waitsForAnAnswer
    }

    // The process group of a worker that the shell of the session started. Such a worker can
    // leave without a signal.
    var workerGroup: Int32? {
        guard case .job(let group) = worker else {
            return nil
        }
        return group
    }

    mutating func take(_ signal: TerminalSignal, from sender: Sender, now: ContinuousClock.Instant) {
        let isFromAProgramWithRecords = !records.isEmpty && sender == worker
        switch signal {
        case .programStatus(let status):
            take(status, from: sender)
        case .prompt:
            // Such a prompt comes from a shell that the worker runs, for example on a different
            // computer. A prompt of the shell of the session says nothing about the worker: the
            // keeper looks if that program is gone.
            guard isFromAProgramWithRecords else {
                return
            }
            records.theProgramIsGone()
            showTheRecords()
        // The status of a program is exact. Its other signals only repeat it.
        case .progress where isFromAProgramWithRecords, .notification where isFromAProgramWithRecords, .bell where isFromAProgramWithRecords:
            break
        case .progress(isShown: true):
            // The prompt of a shell can send progress marks, and a program that is gone cannot
            // end its progress anymore. Such a mark would stay for the life of the session.
            guard sender != .shell else {
                return
            }
            worker = sender
            records = ProgramRecords()
            show(.working)
        case .progress(isShown: false):
            // Only a program that worked is done. A shell that removes a progress mark at each
            // prompt did no work. A program that called for the user still waits for the answer.
            guard records.isEmpty else {
                return
            }
            if activity == .working {
                show(.done)
            } else if activity == .needsInput, activityBeforeTheCall == .working {
                activityBeforeTheCall = .done
            }
        case .notification(let text):
            call(with: SessionReport.cardText(text))
        case .bell:
            // A program that works makes noise that is no call for the user, such as the bell
            // of a build. A notification is different: the program asks for the user with it.
            guard activity != .working else {
                return
            }
            if let lastKey, now < lastKey + Self.bellAfterAKey {
                return
            }
            call(with: nil)
        }
    }

    // The user typed, pasted or clicked in the session. So the user saw what the program called
    // for. A move of the mouse over a window is no such answer.
    mutating func userTyped(_ bytes: [UInt8], now: ContinuousClock.Instant) {
        let bytes = Self.withoutTheReleasesOfKeys(bytes)
        guard !bytes.isEmpty, !Self.hasOnlyMouseMoves(bytes) else {
            return
        }
        lastKey = now
        let isASecondCancel = cancelledBefore
        cancelledBefore = false
        guard activity == .needsInput else {
            return
        }
        guard records.activity == .needsInput else {
            show(activityBeforeTheCall)
            return
        }
        // The program tells itself when its question has an answer. A key can only move the choice
        // in its list of answers. A file on a different computer can have a status in it that only looks
        // like a question, and no program there takes it away. So the user can do that with Escape or
        // Ctrl+C, two times. A real question ends at the first one, and the program tells that. After
        // the first one, Codex can also show a next question, and it tells nothing then.
        if records.waitsForAnAnswer {
            guard Self.keysThatCancel.contains(String(decoding: bytes, as: UTF8.self)) else {
                return
            }
            guard isASecondCancel else {
                cancelledBefore = true
                return
            }
            records.theUserCancelledTheQuestions()
        } else {
            records.theUserSawTheErrors()
        }
        showTheRecords()
    }

    // Escape and Ctrl+C, also in the forms of the kitty keyboard protocol and of xterm. A program chooses
    // the form.
    static let keysThatCancel: Set<String> = [
        "\u{1B}", "\u{1B}[27u", "\u{1B}[27;1u", "\u{1B}[27;1:1u",
        "\u{03}", "\u{1B}[99;5u", "\u{1B}[99;5:1u", "\u{1B}[27;5;99~",
    ]

    // With the kitty keyboard protocol, a program can ask for the release of each key too. The terminal then
    // sends `ESC [ 27;1:3u` after Escape: the key, the modifiers and the kind of the event, which is 3. A
    // press and its release can arrive together.
    static func withoutTheReleasesOfKeys(_ bytes: [UInt8]) -> [UInt8] {
        var kept: [UInt8] = []
        var rest = bytes[...]
        while let start = rest.firstIndex(of: 0x1B) {
            kept += rest[..<start]
            rest = rest[start...]
            let end = endOfARelease(atTheStartOf: rest) ?? rest.index(after: start)
            if end == rest.index(after: start) {
                kept.append(0x1B)
            }
            rest = rest[end...]
        }
        return kept + rest
    }

    private static func endOfARelease(atTheStartOf bytes: ArraySlice<UInt8>) -> Int? {
        guard bytes.starts(with: [0x1B, 0x5B]) else {
            return nil
        }
        let afterTheStart = bytes.dropFirst(2)
        let values = afterTheStart.prefix { (UInt8(ascii: "0")...UInt8(ascii: ";")).contains($0) }
        guard values.endIndex < bytes.endIndex, (0x40...0x7E).contains(bytes[values.endIndex]) else {
            return nil
        }
        let parts = values.split(separator: UInt8(ascii: ";"), omittingEmptySubsequences: false)
        guard parts.count >= 2, parts[1].split(separator: UInt8(ascii: ":"), omittingEmptySubsequences: false).dropFirst().elementsEqual([[UInt8(ascii: "3")]]) else {
            return nil
        }
        return values.endIndex + 1
    }

    // A tool that leaves sends no signal for that. When the program that showed the progress is
    // gone, the session shows as a terminal again. A call for the user stays until an answer: a
    // short command can call at the end of long work.
    mutating func forgetAWorkerThatIsGone(_ isGone: (Int32) -> Bool) {
        guard let workerGroup, isGone(workerGroup) else {
            return
        }
        worker = nil
        let itsQuestionIsGone = records.waitsForAnAnswer
        records = ProgramRecords()
        guard activity == .needsInput, !itsQuestionIsGone else {
            show(nil)
            return
        }
        activityBeforeTheCall = nil
    }

    // A program that ended directly after its status also shows as the shell. Its work is over then,
    // and nobody can answer its question anymore. Only an error still calls for the user.
    private mutating func take(_ status: ProgramStatus, from sender: Sender) {
        guard sender != .shell else {
            if status.state == .error {
                call(with: ProgramRecords.textOfAnError(status))
            }
            return
        }
        if sender != worker {
            records = ProgramRecords()
        }
        // A program can remove the records of an earlier program at its start.
        if records.isEmpty, status.state == .clear {
            return
        }
        worker = sender
        cancelledBefore = false
        records.take(status)
        showTheRecords()
    }

    private mutating func showTheRecords() {
        show(records.activity)
        text = records.text
    }

    private mutating func call(with text: String?) {
        if activity != .needsInput {
            activityBeforeTheCall = activity
        }
        activity = .needsInput
        // A bell after a notification keeps the text of that notification.
        self.text = text ?? self.text
    }

    private mutating func show(_ activity: SessionActivity?) {
        self.activity = activity
        text = nil
        activityBeforeTheCall = nil
    }

    // A terminal reports the mouse as `ESC [ <` with three numbers and a final M or m, or as
    // `ESC [ M` with three bytes. The first value has the button. Its bit 32 tells that the mouse
    // only moved.
    static func hasOnlyMouseMoves(_ bytes: [UInt8]) -> Bool {
        var rest = bytes[...]
        guard !rest.isEmpty else {
            return false
        }
        while !rest.isEmpty {
            guard rest.starts(with: [0x1B, 0x5B]) else {
                return false
            }
            let body = rest.dropFirst(2)
            let button: Int
            if body.first == UInt8(ascii: "<"), let end = body.firstIndex(where: { $0 == UInt8(ascii: "M") || $0 == UInt8(ascii: "m") }) {
                let numbers = body[body.index(after: body.startIndex)..<end].split(separator: UInt8(ascii: ";"), omittingEmptySubsequences: false)
                guard numbers.count == 3, let first = Int(String(decoding: numbers[0], as: UTF8.self)), numbers.dropFirst().allSatisfy({ Int(String(decoding: $0, as: UTF8.self)) != nil }) else {
                    return false
                }
                button = first
                rest = body[body.index(after: end)...]
            } else if body.first == UInt8(ascii: "M"), body.count >= 4 {
                button = Int(body[body.index(after: body.startIndex)]) - 32
                rest = body.dropFirst(4)
            } else {
                return false
            }
            guard button & 32 != 0 else {
                return false
            }
        }
        return true
    }
}
