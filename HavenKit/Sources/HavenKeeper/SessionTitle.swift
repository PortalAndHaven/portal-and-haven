import HavenCore
import HavenLink
import HavenScreen

// The title of the session as the lists show it: the window title of the program, or else the title that
// the program gives with its status (OSC 7501). The windows of the session get the window title as the
// program sent it.
struct SessionTitle: Equatable {
    // The characters of the braille block. A program shows one of them after the other at the start of
    // its title while it works, up to 10 times each second. The lists have a state for that.
    private static let turningMarks: ClosedRange<UInt32> = 0x2800...0x28FF

    private var windowTitle: String?
    private var statusTitle: String?

    var text: String? {
        guard let windowTitle, !windowTitle.isEmpty else {
            return statusTitle ?? windowTitle
        }
        return windowTitle
    }

    // While a program tells that it waits for the user, its title can blink with "Action required".
    // The state tells that already, so the title from before the question stays.
    mutating func take(_ title: String?, whileTheProgramAsks programAsks: Bool) {
        guard !programAsks else {
            return
        }
        windowTitle = title.map(Self.withoutTheTurningMark).map(Self.withoutTheNameOfTheProgram)
        if hasAWindowTitle {
            statusTitle = nil
        }
    }

    // Antigravity CLI sets no window title. It gives the title of the conversation with its status. Next
    // to a window title, that title does not count. It must not show later, when its program can be gone.
    mutating func take(_ signal: TerminalSignal) {
        switch signal {
        case .programStatus(let status) where status.id.isEmpty:
            let title = status.state == .clear ? "" : PlainText.name(status.title, longest: SessionSummary.longestName)
            statusTitle = title.isEmpty || hasAWindowTitle ? nil : title
        case .prompt:
            statusTitle = nil
        default:
            break
        }
    }

    // The shell that follows a program gives no status, so it cannot take back the title of that program.
    mutating func forgetTheTitleOfTheStatus() {
        statusTitle = nil
    }

    private var hasAWindowTitle: Bool {
        windowTitle?.isEmpty == false
    }

    private static func withoutTheTurningMark(_ title: String) -> String {
        guard let first = title.unicodeScalars.first, turningMarks.contains(first.value) else {
            return title
        }
        let rest = title.unicodeScalars.drop { turningMarks.contains($0.value) || $0.properties.isWhitespace }
        return rest.isEmpty ? title : withoutTheWork(String(rest))
    }

    // Grok Build puts what it does now between the turning mark and its title, as in
    // "⠙ - Waiting for response… - Fix the tests - grok". So its name in the lists would change all the time.
    private static func withoutTheWork(_ title: String) -> String {
        guard title.hasPrefix("- "), let end = title.dropFirst(2).firstRange(of: " - "), end.upperBound < title.endIndex else {
            return title
        }
        return String(title[end.upperBound...])
    }

    // OpenCode sends "OC | Fix the tests", and Grok Build sends "Fix the tests - grok". In a narrow list,
    // that takes the place of the name itself.
    private static func withoutTheNameOfTheProgram(_ title: String) -> String {
        for start in ["OC | "] where title.hasPrefix(start) && title.count > start.count {
            return String(title.dropFirst(start.count))
        }
        for end in [" - grok"] where title.hasSuffix(end) && title.count > end.count {
            return String(title.dropLast(end.count))
        }
        return title
    }
}
