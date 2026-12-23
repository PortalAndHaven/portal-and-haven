import Foundation
import HavenClient
import HavenCore
import HavenLink

enum WaitResult: Sendable {
    // The AI tool is done or needs the user, the command of the terminal is over, or the session
    // ended with a state that Haven keeps.
    case finished(SessionSummary)
    // The session ended and Haven keeps nothing of it, as for a terminal. This is its last state.
    case gone(SessionSummary)
    case timeIsOver(SessionSummary)
}

extension HavenWork {
    // The daemon starts again at an update of Haven. A wait goes on after it.
    private static let longestBreak = Duration.seconds(20)
    // An AI tool with no report did not get a prompt, or it still starts.
    private static let timeWithoutAReport = Duration.seconds(10)
    private static let checkTime = Duration.milliseconds(300)

    func wait(for session: SessionSummary, time: Duration) async throws -> WaitResult {
        let clock = ContinuousClock()
        let deadline = clock.now + time
        let talk = SessionTalk(session.id, of: link)
        var last = session
        var noReportSince: ContinuousClock.Instant?
        var looksWithNoCommand = 0

        while true {
            let snapshot = try await link.wait(for: .zero, bridging: Self.longestBreak) { $0 }
            guard let current = snapshot?.session(session.id) else {
                return .gone(last)
            }
            last = current
            if current.isEnded {
                return .finished(current)
            }

            switch current.activity {
            case .needsInput, .done:
                return .finished(current)
            case .working:
                noReportSince = nil
                looksWithNoCommand = 0
            case nil where current.isOfAnAITool:
                let since = noReportSince ?? clock.now
                noReportSince = since
                if clock.now >= since + Self.timeWithoutAReport {
                    return .finished(current)
                }
            case nil where current.program == .terminal:
                // The shell starts a command a moment after the Enter key. So one look is not enough.
                looksWithNoCommand = await commandRuns(in: current, talk) ? 0 : looksWithNoCommand + 1
                if looksWithNoCommand == 2 {
                    return .finished(current)
                }
            case nil:
                break
            }

            guard clock.now < deadline else {
                return .timeIsOver(current)
            }
            try await Task.sleep(for: min(Self.checkTime, max(deadline - clock.now, .milliseconds(1))))
        }
    }

    // A session that ends at this moment gives an error. The next look then finds its end.
    private func commandRuns(in session: SessionSummary, _ talk: SessionTalk) async -> Bool {
        do {
            if let runs = try await talk.commandRuns() {
                return runs
            }
            return try await link.connection.programRuns(in: session.id)
        } catch {
            return true
        }
    }
}
