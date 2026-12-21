import Foundation

// The search with Cmd+F in the terminal of a session, as in the drawing "Session · Mac · Find". The
// terminal engine searches the text that it keeps and marks each match. It reports how many
// matches it found and which one is chosen. This has the typed text, the reports, and the next
// action for the engine.
public struct FindInSession: Equatable, Sendable {
    // The newest match is at the bottom, so the search starts there and goes up.
    public enum Direction: Sendable {
        case older
        case newer

        public var engineAction: String {
            switch self {
            case .older: "navigate_search:next"
            case .newer: "navigate_search:previous"
            }
        }
    }

    public static let endOfTheSearch = "end_search"

    public private(set) var text = ""
    // Nil while the engine did not report it for this text.
    private var total: Int?
    // The number of the chosen match. The engine counts from 0, and the newest match has 0.
    private var chosen: Int?
    private var choseTheNewest = false

    public init() {}

    // The action for a new text. An empty text stops the search of the engine.
    public mutating func typed(_ newText: String) -> String {
        text = newText
        total = nil
        chosen = nil
        choseTheNewest = false
        return "search:\(newText)"
    }

    // The engine chooses no match by itself. So the first report with a match gives an action
    // that chooses the newest one.
    public mutating func reported(total newTotal: Int?) -> String? {
        total = newTotal
        guard !text.isEmpty, !choseTheNewest, let newTotal, newTotal > 0 else {
            return nil
        }
        choseTheNewest = true
        return Direction.older.engineAction
    }

    public mutating func reported(chosen newChosen: Int?) {
        chosen = newChosen
    }

    public var hasMatches: Bool {
        !text.isEmpty && (total ?? 0) > 0
    }

    // "2 of 5" or "No results". Nil with no text, and until the engine reported a chosen match.
    public var count: String? {
        guard !text.isEmpty, let total else {
            return nil
        }
        guard total > 0 else {
            return "No results"
        }
        return chosen.map { "\($0 + 1) of \(total)" }
    }
}

// The engine scrolls to a match that is out of view and puts it on the top line. The box of the
// search is at the top right, so it can cover the end of that line. The terminal then scrolls some
// lines more, and the match shows below the box.
public struct ScrollBelowTheFindBox: Equatable, Sendable {
    // The rows of the terminal: `offset` rows are above the view, the view shows `visible` rows,
    // and there are `total` rows.
    public struct Position: Equatable, Sendable {
        public let offset: Int
        public let visible: Int
        public let total: Int

        public init(offset: Int, visible: Int, total: Int) {
            self.offset = offset
            self.visible = visible
            self.total = total
        }
    }

    // The engine scrolls directly after the action. A later scroll is of the user or of new output.
    public static let longestWait: TimeInterval = 0.5

    private var before: (position: Position, time: TimeInterval)?

    public init() {}

    // Portal asks for a match now.
    public mutating func asked(at position: Position?, time: TimeInterval) {
        before = position.map { ($0, time) }
    }

    // The action for a new position. Nil for a scroll that is not to a match. At the end of the
    // text the match is somewhere in the view and not on the top line, so the view stays there.
    public mutating func reported(_ position: Position, time: TimeInterval, linesBelowTheTop lines: Int) -> String? {
        guard let before, before.position.offset != position.offset else {
            return nil
        }
        self.before = nil
        guard time - before.time <= Self.longestWait, position.offset + position.visible < position.total, lines > 0 else {
            return nil
        }
        return "scroll_page_lines:-\(lines)"
    }

    public static func == (one: ScrollBelowTheFindBox, other: ScrollBelowTheFindBox) -> Bool {
        one.before?.position == other.before?.position && one.before?.time == other.before?.time
    }
}
