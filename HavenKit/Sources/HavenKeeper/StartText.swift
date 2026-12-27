import HavenCore

// The text of a template for a terminal. The daemon gives it directly after the start of the
// session. The keeper types it into the program one time, when the program is ready to read the
// keyboard. Then it types the Enter key.
//
// The keeper cannot ask a program if it is ready. So it uses three signs:
// 1. The AI tool of the session reported its start to Haven.
// 2. The shell of a terminal session has the keyboard, so no command of its start files runs.
// 3. The program wrote to the screen.
// With the first or the second sign, a short time with no output is enough. Without them, the
// time is longer.
//
// An AI tool starts with its prompt as an argument, so it gets no typed text. One case is left: a
// shell for which Haven does not know how it passes on an argument. The text then waits for the
// first sign. Before its start, an AI tool can ask the user a question, for example if they trust
// the folder. The text and the Enter key would answer it.
struct StartText {
    enum Step: Equatable {
        case text([UInt8])
        case enter
    }

    // A program draws its first screen in pieces. It reads the keyboard after the last piece.
    static let quietTime = Duration.milliseconds(500)
    static let quietTimeWithoutASign = Duration.seconds(2)
    // An AI tool reads a text that comes together with the Enter key as a paste. The Enter key
    // is then a new line in the prompt. So the Enter key comes later, as a key of its own.
    static let waitBeforeEnter = Duration.milliseconds(250)
    // A text that arrives minutes after the start is a surprise for the user, who can type in
    // the session by then. So the text goes after this time.
    static let longestWait = Duration.seconds(60)
    static let checkTime = Duration.milliseconds(100)

    private enum Stage: Equatable {
        case none
        case waits([UInt8], since: ContinuousClock.Instant)
        // `at` is the last moment at which the program had not read the whole text.
        case typed(at: ContinuousClock.Instant, first: ContinuousClock.Instant)
        case done
    }

    // Why the program did not get the text, or not the Enter key after it.
    enum Loss: Equatable {
        case programWasNotReady
        case programEnded
        case textIsTooLong
    }

    private let isForAnAITool: Bool
    private(set) var loss: Loss?
    // Only the first text counts.
    private var hasAText = false
    private var stage = Stage.none
    private var toolReported = false
    private var lastOutput: ContinuousClock.Instant?
    private var programWroteAfterItsStart = false

    init(isForAnAITool: Bool = false) {
        self.isForAnAITool = isForAnAITool
    }

    // True while the text waits for the program.
    var isWaiting: Bool {
        if case .waits = stage {
            return true
        }
        return false
    }

    // True until the program got the text and the Enter key after it. What a client types then
    // comes after them.
    var isBusy: Bool {
        switch stage {
        case .none, .done: false
        case .waits, .typed: true
        }
    }

    // Only the first text counts. False for a text that the keeper does not take.
    @discardableResult
    mutating func take(_ text: [UInt8], now: ContinuousClock.Instant) -> Bool {
        let text = TypedText.withoutKeys(text)
        guard !hasAText, !text.isEmpty else {
            return false
        }
        guard text.count <= TypedText.longest else {
            loss = .textIsTooLong
            return false
        }
        hasAText = true
        guard stage == .none else {
            loss = .programEnded
            return false
        }
        stage = .waits(text, since: now)
        return true
    }

    mutating func theToolReportedItsStart() {
        toolReported = true
    }

    // The program that the text was for is gone. The text is gone too, and a text that arrives
    // later is not taken: the keeper types only into the program that the text was for.
    mutating func drop() {
        if isBusy {
            loss = .programEnded
        }
        stage = .done
    }

    // The keeper tells each output from the start of the session, because the text can arrive
    // after the first screen of the program. `programRuns` is false while the login shell of the
    // session still reads its start files. Its output then is not from the program that gets
    // the text.
    mutating func theSessionWrote(now: ContinuousClock.Instant, programRuns: Bool) {
        lastOutput = now
        if programRuns {
            programWroteAfterItsStart = true
        }
    }

    // The output so far was of a command of the start files of the login shell. So the text
    // waits for the first output of the program again.
    mutating func theOutputWasNotOfTheProgram() {
        programWroteAfterItsStart = false
    }

    // The keeper found no sign of the program in time. So the output so far counts as output
    // of the program.
    mutating func theEarlierOutputCounts() {
        if lastOutput != nil {
            programWroteAfterItsStart = true
        }
    }

    // What the keeper types now. Nil when it is not the time for the next step. `textIsRead` is
    // false while the program did not take each byte of the typed text yet. The Enter key then
    // waits, because it must come after the text.
    // `aCommandHasTheKeyboard` is true while the shell of a terminal session runs a command
    // that reads the keyboard, for example a question of its start files. The text is for the
    // shell, so it waits.
    mutating func next(now: ContinuousClock.Instant, shellIsIdle: Bool, textIsRead: Bool, aCommandHasTheKeyboard: Bool) -> Step? {
        switch stage {
        case .none, .done:
            return nil
        case .waits(let text, let since):
            guard now < since + Self.longestWait else {
                stage = .done
                loss = .programWasNotReady
                return nil
            }
            guard !aCommandHasTheKeyboard, isReady(now: now, shellIsIdle: shellIsIdle) else {
                return nil
            }
            stage = .typed(at: now, first: now)
            return .text(text)
        case .typed(let at, let first):
            // A program that does not read its keyboard for a minute gets no Enter key.
            guard now < first + Self.longestWait else {
                stage = .done
                loss = .programWasNotReady
                return nil
            }
            guard textIsRead else {
                stage = .typed(at: now, first: first)
                return nil
            }
            guard now >= at + Self.waitBeforeEnter else {
                return nil
            }
            stage = .done
            return .enter
        }
    }

    private func isReady(now: ContinuousClock.Instant, shellIsIdle: Bool) -> Bool {
        guard let lastOutput else {
            return false
        }
        if toolReported {
            return now >= lastOutput + Self.quietTime
        }
        guard !isForAnAITool, programWroteAfterItsStart else {
            return false
        }
        return now >= lastOutput + (shellIsIdle ? Self.quietTime : Self.quietTimeWithoutASign)
    }

    // The next moment when the loop of the keeper must look again.
    func deadline(now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        switch stage {
        case .none, .done: nil
        case .waits: now + Self.checkTime
        case .typed(let at, _): at + Self.waitBeforeEnter
        }
    }

    // The Enter key. A program that asked for each key as an escape sequence gets that form.
    static func enter(allKeysAsEscapeCodes: Bool) -> [UInt8] {
        allKeysAsEscapeCodes ? Array("\u{1B}[13u".utf8) : [0x0D]
    }
}
