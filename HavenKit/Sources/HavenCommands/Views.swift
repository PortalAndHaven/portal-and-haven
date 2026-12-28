import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire

// What the commands with `--json` print and what the MCP server gives. The two have the same form.

enum SessionStateName: String, Encodable, Sendable {
    case working
    case needsYou = "needs_you"
    case done
    // A terminal, or an AI tool before its first prompt.
    case idle
    case ended
    case endedWithError = "ended_with_error"
    // Haven did not see the end, for example after a restart of the Mac.
    case lost

    init(_ state: SessionState) {
        self = switch state {
        case .working: .working
        case .needsInput: .needsYou
        case .done: .done
        case .terminal: .idle
        case .ended: .ended
        case .endedWithError: .endedWithError
        case .lost: .lost
        }
    }

    var words: String {
        rawValue.replacingOccurrences(of: "_", with: " ")
    }
}

struct SessionView: Encodable, Sendable {
    var id: String
    var name: String
    var project: String?
    var group: String?
    var program: String
    var state: SessionStateName
    // What the program asks the user. Only while it needs the user.
    var question: String?
    var folder: String
    var startedAt: Date
    var endedAt: Date?
    var exitCode: Int32?
    // The number of windows that show the session.
    var windows: Int?

    init(_ session: SessionSummary, in snapshot: HavenSnapshot) {
        id = session.id.rawValue
        name = session.shownName
        project = snapshot.project(session.project)?.name
        group = snapshot.group(of: session)?.name
        program = session.tool == "claude-code" ? "Claude Code" : session.programName
        state = SessionStateName(session.state)
        question = session.activity == .needsInput ? session.activityText : nil
        folder = session.folder
        startedAt = session.startedAt
        endedAt = session.endedAt
        exitCode = session.exitCode
        windows = session.windows
    }
}

struct ProjectView: Encodable, Sendable {
    struct Group: Encodable, Sendable {
        var id: String
        var name: String
        var sessions: Int
    }

    var id: String
    var name: String
    var folder: String
    // The number of sessions that run, with those in a group.
    var sessions: Int
    var groups: [Group]

    init(_ project: Project, in snapshot: HavenSnapshot) {
        let running = snapshot.sessions.filter { $0.project == project.id && !$0.isEnded }
        id = project.id.uuidString
        name = project.name
        folder = project.folder
        sessions = running.count
        groups = snapshot.groups(of: project.id).map { group in
            Group(id: group.id.uuidString, name: group.name, sessions: running.count { $0.group == group.id })
        }
    }
}

struct TemplateView: Encodable, Sendable {
    struct Value: Encodable, Sendable {
        var number: Int
        var question: String
        var kind: String
        var choices: [String]?
    }

    var id: String
    var name: String
    var program: String
    // What Haven types at the start, with a mark such as {1} for each value.
    var text: String
    var values: [Value]
    // Nil when the start of a session must choose the project.
    var project: String?
    var group: String?
    var icon: String?

    init(_ template: Template, in snapshot: HavenSnapshot) {
        id = template.id.uuidString
        name = template.name
        program = template.program == .claudeCode ? "Claude Code" : "Terminal"
        text = template.text
        values = template.variables.map {
            Value(number: $0.number, question: $0.question, kind: $0.asksForAChoice ? "choice" : $0.kind == .number ? "number" : "text", choices: $0.asksForAChoice ? $0.choices : nil)
        }
        let project = template.project.flatMap(snapshot.project)
        self.project = project?.name
        group = project?.group(template.group)?.name
        icon = template.icon.isEmpty ? nil : template.icon
    }
}

struct DeviceView: Encodable, Sendable {
    // Nil for Portal on the Mac with Haven, which needs no pairing.
    var id: String?
    var name: String
    var kind: String
    var isConnected: Bool
    var lastSeen: Date?

    init(_ device: Device) {
        id = device.id.uuidString
        name = device.name
        kind = switch device.kind {
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        case .mac: "Mac"
        }
        isConnected = device.isConnected
        lastSeen = device.isConnected ? nil : device.lastSeen
    }
}

struct HavenView: Encodable, Sendable {
    var id: String
    var name: String
    var isThisMac: Bool
    var isConnected: Bool
}

struct TextView: Encodable, Sendable {
    var session: String
    var text: String
    var hasEarlierLines: Bool
    // True when the program draws the whole window itself, so there is no history to read.
    var isOnlyTheWindow: Bool

    init(_ text: SessionText, of session: SessionSummary) {
        self.session = session.id.rawValue
        self.text = text.text
        hasEarlierLines = text.hasEarlierLines
        isOnlyTheWindow = text.isOnlyTheWindow
    }
}

struct WaitView: Encodable, Sendable {
    // False when the time was over first.
    var isFinished: Bool
    var session: SessionView
}

struct PairingView: Encodable, Sendable {
    // The code of 6 numbers for Portal on a different Mac.
    var codeForAMac: String?
    var expiresAt: Date
    var next: String

    init(_ pairing: LinkPairing) {
        codeForAMac = pairing.macCode
        expiresAt = pairing.expiresAt
        next = "Haven shows the window \"Add a device\" on this Mac. The user chooses \"Add a Haven\" in Portal on the new device. An iPhone or an iPad then scans the QR code in that window. On a Mac, the user types the code. The user then clicks Confirm in that window."
    }
}

// What an AI tool gets for a new pairing. The code is only for the user, who sees it in the window.
struct OpenedPairingView: Encodable, Sendable {
    var next = "Haven shows the window \"Add a device\" with the code on this Mac. The code is only for the user. The user chooses \"Add a Haven\" in Portal on the new device. An iPhone or an iPad then scans the QR code in that window. On a Mac, the user types the code from the window. The user then clicks Confirm in that window."
}

struct SettingView: Encodable, Sendable {
    var name: String
    var value: String
    var about: String
    var options: [String]?
}

enum Output {
    static func json(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    // A long value, such as the text of a template, on one line of a table.
    static func short(_ text: String, longest: Int = 60) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > longest ? "\(line.prefix(longest - 1))…" : line
    }

    // A name can come from a different Mac. With a new line in it, the name could add a false row. The
    // spaces at the start stay, because they belong to the table.
    private static func onOneLine(_ cell: String) -> String {
        let indent = cell.prefix { $0 == " " }
        return indent + PlainText.name(String(cell.dropFirst(indent.count)), longest: longestCell)
    }

    private static let longestCell = 500

    static func table(header: [String], rows: [[String]]) -> String {
        let rows = rows.map { $0.map(onOneLine) }
        let widths = header.indices.map { column in
            ([header] + rows).map { $0[column].count }.max() ?? 0
        }
        return ([header] + rows)
            .map { row in
                // The spaces at the start of a row show that it belongs to the row above it.
                let line = row.enumerated()
                    .map { $0.element.padding(toLength: widths[$0.offset], withPad: " ", startingAt: 0) }
                    .joined(separator: "  ")
                return String(line.reversed().drop { $0 == " " }.reversed())
            }
            .joined(separator: "\n")
    }

    // The lines "Name:  value", without the ones with no value.
    static func lines(_ values: [(String, String?)]) -> String {
        let shown = values.compactMap { name, value in value.map { (name: "\(name):", value: onOneLine($0)) } }
        let width = shown.map(\.name.count).max() ?? 0
        return shown.map { "  \($0.name.padding(toLength: width, withPad: " ", startingAt: 0))  \($0.value)" }.joined(separator: "\n")
    }
}
