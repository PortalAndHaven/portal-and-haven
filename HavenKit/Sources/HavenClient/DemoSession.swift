import Foundation
import HavenCore
import HavenLink

// The terminal of one session of the demo. It plays back sample text and shows what the user
// types. It starts no program.
struct DemoSession {
    static let note = "This is a demo. Real commands run on your Mac."

    // What the session does after the user pressed Return.
    enum Outcome: Equatable {
        // A session of an AI tool works for a moment first, and `finish` then shows the answer.
        case works
        case answered
    }

    private struct Question: Sendable {
        struct Choice: Sendable {
            let text: String
            let answer: [DemoLine]
        }

        let title: [DemoLine]
        let choices: [Choice]
        // The number of the choice that Escape takes.
        let cancel: Int
    }

    private enum Input {
        case question(Question, chosen: Int)
        case prompt
        // The name before the "%" of the shell.
        case shell(String)
        // It takes no input until `finish`.
        case works(answer: [DemoLine])
    }

    private var lines: [DemoLine]
    private var input: Input
    private var typed = ""

    private static let longestInput = 2000

    // MARK: - The start of a session

    init(of session: SessionSummary, startText: String? = nil, continuesAnEarlierSession: Bool = false) {
        guard session.isOfAnAITool else {
            let folder = URL(filePath: session.folder).lastPathComponent
            input = .shell("demo \(folder) %")
            lines = session.name == nil ? [] : Self.shellLines(of: folder)
            if let startText {
                lines += Self.answerOfTheShell(to: startText, after: "demo \(folder) %")
            }
            return
        }
        input = .prompt
        if continuesAnEarlierSession {
            lines = [.asked("Add a rate limit to the gateway."), .empty, .said("This session continues where it stopped.", "What do you want to do next?"), .empty]
            return
        }
        if let startText {
            lines = [.asked(startText), .empty, .said(Self.note), .empty]
            return
        }
        // The user can give the session a different name, so the id finds the text.
        let sample = SampleProjects.all.flatMap(\.sessions).first { $0.id == session.id }?.name ?? ""
        lines = Self.samples[sample] ?? [.dim("New session"), .empty]
        if let question = Self.questions[sample], session.needsTheUser {
            input = .question(question, chosen: 0)
        }
    }

    // MARK: - The keys of the user

    // Nil when the keys only changed the text on the screen.
    mutating func type(_ bytes: [UInt8]) -> Outcome? {
        var outcome: Outcome?
        for key in DemoKey.keys(in: bytes) {
            outcome = press(key) ?? outcome
        }
        return outcome
    }

    private mutating func press(_ key: DemoKey) -> Outcome? {
        switch input {
        case .question(let question, let chosen):
            return press(key, at: question, chosen: chosen)
        case .works:
            return nil
        case .prompt, .shell:
            break
        }
        switch key {
        case .text(let text):
            typed = String((typed + text).prefix(Self.longestInput))
        case .backspace:
            _ = typed.popLast()
        case .cancel, .escape:
            typed = ""
        case .up, .down:
            break
        case .enter:
            return send()
        }
        return nil
    }

    private mutating func press(_ key: DemoKey, at question: Question, chosen: Int) -> Outcome? {
        let count = question.choices.count
        switch key {
        case .up:
            input = .question(question, chosen: (chosen + count - 1) % count)
        case .down:
            input = .question(question, chosen: (chosen + 1) % count)
        case .enter:
            return answer(question, with: chosen)
        case .escape, .cancel:
            return answer(question, with: question.cancel)
        case .text(let text):
            if let number = Int(text), (1...count).contains(number) {
                return answer(question, with: number - 1)
            }
        case .backspace:
            break
        }
        return nil
    }

    private mutating func answer(_ question: Question, with choice: Int) -> Outcome {
        input = .works(answer: question.choices[choice].answer)
        return .works
    }

    private mutating func send() -> Outcome? {
        let text = typed.trimmingCharacters(in: .whitespaces)
        typed = ""
        if case .shell(let prompt) = input {
            lines += Self.answerOfTheShell(to: text, after: prompt)
            return .answered
        }
        guard !text.isEmpty else {
            return nil
        }
        lines += [.asked(text), .empty]
        input = .works(answer: lines + [.said(Self.note), .empty])
        return .works
    }

    // The end of the work after `Outcome.works`.
    mutating func finish() {
        if case .works(let answer) = input {
            lines = answer
            input = .prompt
        }
    }

    // The clear key of the terminal. The line that the user types on stays.
    mutating func clear() {
        lines = []
    }

    // MARK: - The screen

    // The complete screen for a window of this size. The text is at the bottom, as in the drawings.
    func screen(columns: Int, rows: Int) -> [UInt8] {
        let columns = max(columns, 10)
        var shown = lines.flatMap { $0.rows(columns: columns) }
        var cursor: (rowsFromTheBottom: Int, column: Int)?
        switch input {
        case .question(let question, let chosen):
            shown += Self.box(of: question, chosen: chosen, columns: columns)
            shown.append(DemoLine.dim("   Esc to cancel").rows(columns: columns)[0])
        case .works:
            shown += [DemoLine([.init("✳ ", .accent), .init("Working…", .accent)]).rows(columns: columns)[0], []]
        case .prompt:
            let row = DemoRow([.init(String(repeating: "─", count: columns), .faint)])
            let text = DemoLine([.init("> "), .init(typed)], wraps: .atEachCharacter).rows(columns: columns)
            shown += [row] + text + [row, DemoRow([.init("  ? for shortcuts", .dim)])]
            cursor = (2, text.last?.width ?? 0)
        case .shell(let prompt):
            let text = DemoLine([.init("\(prompt) "), .init(typed)], wraps: .atEachCharacter).rows(columns: columns)
            shown += text
            cursor = (0, text.last?.width ?? 0)
        }
        shown = Array(repeating: [], count: max(0, rows - shown.count)) + shown

        // One update for the engine, so the screen does not flash. The clear also takes the lines
        // above the screen, because each of them comes again.
        var text = "\u{1B}[?2026h\u{1B}[?25l\u{1B}[H\u{1B}[2J\u{1B}[3J"
        text += shown.map(\.sequence).joined(separator: "\r\n")
        if let cursor {
            text += cursor.rowsFromTheBottom > 0 ? "\u{1B}[\(cursor.rowsFromTheBottom)A" : ""
            text += "\u{1B}[\(min(cursor.column, columns - 1) + 1)G\u{1B}[?25h"
        }
        text += "\u{1B}[?2026l"
        return Array(text.utf8)
    }

    private static func box(of question: Question, chosen: Int, columns: Int) -> [DemoRow] {
        let inside = columns - 4
        let choices = question.choices.enumerated().map { index, choice in
            DemoLine([.init(index == chosen ? "❯ \(index + 1). \(choice.text)" : "  \(index + 1). \(choice.text)", index == chosen ? .accent : .plain)], indent: 5)
        }
        let edge = String(repeating: "─", count: columns - 2)
        let rows = (question.title + choices).flatMap { $0.rows(columns: inside) }.map { row in
            [.init("│ ", .accent)] + row + [.init(String(repeating: " ", count: max(0, inside - row.width)) + " │", .accent)]
        }
        return [[.init("╭\(edge)╮", .accent)]] + rows + [[.init("╰\(edge)╯", .accent)]]
    }

    // MARK: - The sample texts

    private static func shellLines(of folder: String) -> [DemoLine] {
        [.plain("demo \(folder) % git status"), .plain("On branch main"), .plain("nothing to commit, working tree clean")]
    }

    private static func answerOfTheShell(to text: String, after prompt: String) -> [DemoLine] {
        [.plain("\(prompt) \(text)")] + (text.isEmpty ? [] : [.plain(note)])
    }

    private static let samples: [String: [DemoLine]] = [
        "PR 228 refund flow": [
            .asked("Review PR 228."), .empty,
            .tool("Read", "(app/Http/Controllers/RefundController.php)"), .result("Read 96 lines"), .empty,
            .said("The refund flow looks good so far. I check the tests next."), .empty,
            .busy("Reviewing…"), .empty,
        ],
        "PR 231 retry logic": [
            .asked("Review PR 231."), .empty,
            .tool("Read", "(app/Services/PaymentService.php)"), .result("Read 212 lines"), .empty,
            .said("The retry logic is correct. I found no problems."), .empty,
        ],
        SampleProjects.paymentRetry: [
            .asked("Read TT-412 and make a plan."), .empty,
            .said("The ticket asks for a retry when a payment fails.", "1. Add a retry count and a next attempt time.", "2. Retry failed payments from a queued job, 3 times.", "3. Email the customer when the last retry fails."), .empty,
            .tool("Read", "(app/Services/PaymentService.php)"), .result("Read 212 lines"), .empty,
            .asked("Add a retry for failed payments. Ticket TT-412."), .empty,
            .said("I read PaymentService and the retry settings."), .empty,
            .tool("Update", "(app/Services/PaymentService.php)"), .result("Updated with 24 additions and 3 removals"), .empty,
            .tool("Write", "(database/migrations/2026_12_03_retries.php)"), .result("Wrote 31 lines"), .empty,
            .said("The migration is ready. I run it on the local database next."), .empty,
        ],
        "TT-398 refund emails": [
            .asked("Send an email after each refund. Ticket TT-398."), .empty,
            .tool("Write", "(docs/refund-emails.md)"), .result("Wrote 11 lines"), .empty,
            .said("The two texts are ready. I write the tests next."), .empty,
            .busy("Writing the tests…"), .empty,
        ],
        "TT-405 export filters": [
            .asked("Add filters to the export. Ticket TT-405."), .empty,
            .tool("Bash", "(php artisan test --filter=Export)"), .result("Tests: 6 passed (14 assertions)"), .empty,
            .said("The filter on the date works. The filter on the customer is next."), .empty,
            .busy("Adding the filter…"), .empty,
        ],
        SampleProjects.checkoutTax: [
            .asked("Show the tax in the checkout. Ticket NW-88."), .empty,
            .tool("Read", "(app/Checkout/TaxRates.php)"), .result("Read 16 lines"), .empty,
            .said("The checkout has no tax rate for Belgium yet."), .empty,
        ],
        "NW-91 product search": [
            .asked("Add a search by name to the product list."), .empty,
            .tool("Read", "(app/Search/ProductSearch.php)"), .result("Read 64 lines"), .empty,
            .tool("Update", "(app/Search/ProductSearch.php)"), .result("Updated with 18 additions and 2 removals"), .empty,
            .tool("Bash", "(php artisan test --filter=Search)"), .result("Tests: 9 passed (21 assertions)"), .empty,
            .said("The product list has a search by name now.", "The 9 tests pass."), .empty,
        ],
    ]

    private static let questions: [String: Question] = [
        SampleProjects.paymentRetry: Question(
            title: [
                .accent("Bash command"), .empty,
                .plain("  php artisan migrate"), .dim("  Run the new migration on the local database"), .empty,
                .plain("Do you want to proceed?"),
            ],
            choices: [
                .init(text: "Yes", answer: migrationRan),
                .init(text: "Yes, and don't ask again for this command", answer: migrationRan),
                .init(text: "No, and tell Claude what to do differently", answer: [
                    .asked("Add a retry for failed payments. Ticket TT-412."), .empty,
                    .said("The migration didn't run. What do you want to change?", note), .empty,
                ]),
            ],
            cancel: 2
        ),
        SampleProjects.checkoutTax: Question(
            title: [.accent("Question"), .empty, .plain("Which tax rate applies to Belgium?")],
            choices: [21, 12, 6].map { rate in
                .init(text: "\(rate)%", answer: taxAnswer("Belgium has a tax rate of \(rate)% in the checkout now."))
            } + [.init(text: "None of these", answer: taxAnswer("The checkout still has no tax rate for Belgium."))],
            cancel: 3
        ),
    ]

    // The drawing "Session · iPhone · Done · Demo".
    private static let migrationRan: [DemoLine] = [
        .asked("Add a retry for failed payments. Ticket TT-412."), .empty,
        .tool("Write", "(database/migrations/2026_12_03_retries.php)"), .result("Wrote 31 lines"), .empty,
        .tool("Bash", "(php artisan migrate)"), .result("2026_12_03_retries: done"), .empty,
        .tool("Bash", "(php artisan test --filter=Payment)"), .result("Tests: 12 passed (30 assertions)"), .empty,
        .said("The migration ran and the 12 tests pass.", note), .empty,
    ]

    private static func taxAnswer(_ text: String) -> [DemoLine] {
        [
            .asked("Show the tax in the checkout. Ticket NW-88."), .empty,
            .tool("Read", "(app/Checkout/TaxRates.php)"), .result("Read 16 lines"), .empty,
            .said(text, note), .empty,
        ]
    }
}

// MARK: - The keys

enum DemoKey: Equatable {
    case text(String)
    case enter
    case backspace
    case escape
    case cancel
    case up
    case down

    // A pasted text can have more lines. Only a Return at its end counts as the key.
    static func keys(in bytes: [UInt8]) -> [DemoKey] {
        var keys: [DemoKey] = []
        var text: [UInt8] = []
        var index = 0

        func endOfTheText() {
            let shown = String(decoding: text, as: UTF8.self).unicodeScalars.filter { $0.properties.generalCategory != .control && !PlainText.changesTheDirection($0) }
            if !shown.isEmpty {
                keys.append(.text(String(String.UnicodeScalarView(shown))))
            }
            text = []
        }

        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            switch byte {
            case 0x0D, 0x0A:
                guard index == bytes.count else {
                    text.append(0x20)
                    continue
                }
                endOfTheText()
                keys.append(.enter)
            case 0x7F, 0x08:
                endOfTheText()
                keys.append(.backspace)
            case 0x03, 0x15:
                endOfTheText()
                keys.append(.cancel)
            case 0x1B:
                endOfTheText()
                let (key, length) = sequence(in: bytes[index...])
                index += length
                keys += key.map { [$0] } ?? []
            default:
                text.append(byte)
            }
        }
        endOfTheText()
        return keys
    }

    // The bytes after an Escape byte: nothing for the key Escape, "[" or "O" for a different key.
    private static func sequence(in rest: ArraySlice<UInt8>) -> (key: DemoKey?, length: Int) {
        guard let first = rest.first, first == UInt8(ascii: "[") || first == UInt8(ascii: "O") else {
            return (.escape, 0)
        }
        guard let final = rest.dropFirst().firstIndex(where: { (0x40...0x7E).contains($0) }) else {
            return (nil, rest.count)
        }
        let length = final - rest.startIndex + 1
        return switch rest[final] {
        case UInt8(ascii: "A"): (.up, length)
        case UInt8(ascii: "B"): (.down, length)
        default: (nil, length)
        }
    }
}
