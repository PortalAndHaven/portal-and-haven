import HavenCore
import HavenWire

// What the haven tool types in the session. A program can read the keyboard slowly, and it reads
// keys that arrive together as a paste. So the keeper types one text or one key at a time, with a
// short time between them.
struct TypingQueue {
    enum Step: Equatable {
        case text([UInt8])
        case key(KeyPress)
        // The program read all that this client typed.
        case done(client: Int)
        // This client typed nothing. It asked when the start text of the session is over.
        case startTextIsOver(client: Int)
        // The program did not read its keyboard in time.
        case notRead(client: Int)
    }

    static let mostWaiting = 32
    // The time after a text is that of a start text, for the same reason.
    static let waitAfterAText = StartText.waitBeforeEnter
    // The window of an AI tool draws again after each key. The next key must find that window.
    static let waitAfterAKey = Duration.milliseconds(100)
    static let longestWait = StartText.longestWait
    static let checkTime = Duration.milliseconds(25)

    private struct Job {
        let client: Int
        let typesNothing: Bool
        var steps: [Step]
        var startedAt: ContinuousClock.Instant?
        // The next step waits for this moment.
        var next: ContinuousClock.Instant?
        var waitAfterTheStep = Duration.zero
    }

    private var jobs: [Job] = []
    private var pauseEnd: ContinuousClock.Instant?

    var isEmpty: Bool {
        jobs.isEmpty
    }

    // False for typing that the keeper does not take.
    mutating func take(_ typing: Typing, from client: Int) -> Bool {
        let text = TypedText.withoutKeys(Array((typing.text ?? "").utf8))
        guard jobs.count < Self.mostWaiting, text.count <= TypedText.longest, typing.keys.count <= Typing.mostKeys else {
            return false
        }
        let steps = (text.isEmpty ? [] : [.text(text)]) + typing.keys.map(Step.key)
        jobs.append(Job(client: client, typesNothing: steps.isEmpty, steps: steps))
        return true
    }

    enum Dropped: Equatable {
        // Each step was typed. The program can end because of the last one, for example after the
        // command `exit`.
        case typed(client: Int)
        case notTyped(client: Int)
        // This client typed nothing. It asked when the start text of the session is over.
        case startTextIsOver(client: Int)
    }

    // The program that the typing was for is gone. Gives the clients that wait for an answer.
    mutating func drop() -> [Dropped] {
        defer { jobs.removeAll() }
        return jobs.enumerated().map { index, job in
            if job.typesNothing {
                return .startTextIsOver(client: job.client)
            }
            return index == 0 && job.steps.isEmpty ? .typed(client: job.client) : .notTyped(client: job.client)
        }
    }

    // The keeper typed the Enter key of the start text. That key gets its time too.
    mutating func pause(from now: ContinuousClock.Instant) {
        pauseEnd = now + Self.waitAfterAKey
    }

    // `inputIsRead` is false while the program did not take each byte of the step before.
    mutating func next(now: ContinuousClock.Instant, inputIsRead: Bool) -> Step? {
        guard var job = jobs.first, pauseEnd.map({ now >= $0 }) ?? true else {
            return nil
        }
        let startedAt = job.startedAt ?? now
        job.startedAt = startedAt

        guard inputIsRead else {
            guard now < startedAt + Self.longestWait else {
                jobs.removeFirst()
                return .notRead(client: job.client)
            }
            job.next = now + job.waitAfterTheStep
            jobs[0] = job
            return nil
        }
        if let next = job.next, now < next {
            jobs[0] = job
            return nil
        }
        guard !job.steps.isEmpty else {
            jobs.removeFirst()
            return job.typesNothing ? .startTextIsOver(client: job.client) : .done(client: job.client)
        }

        let step = job.steps.removeFirst()
        if case .text = step {
            job.waitAfterTheStep = Self.waitAfterAText
        } else {
            job.waitAfterTheStep = Self.waitAfterAKey
        }
        job.next = now + job.waitAfterTheStep
        // A slow program gets the time for each step again.
        job.startedAt = now
        jobs[0] = job
        return step
    }

    // The next moment when the loop of the keeper must look again.
    func deadline(now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        jobs.isEmpty ? nil : now + Self.checkTime
    }
}
