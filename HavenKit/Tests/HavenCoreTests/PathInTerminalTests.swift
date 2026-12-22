import Testing
@testable import HavenCore

// The texts are of Claude Code, of a shell and of other programs. The "^" below a text shows where the
// finger is.
struct PathInTerminalTests {
    private func found(_ text: String, below part: String, columns: Int = 200) -> FileLink? {
        guard let range = text.firstRange(of: part) else {
            return nil
        }
        let offset = text.distance(from: text.startIndex, to: range.lowerBound) + part.count / 2
        return PathInTerminal.find(in: [TerminalRow(text: text)], row: 0, column: offset, columns: columns)
    }

    @Test(arguments: [
        ("● Update(app/Services/PaymentService.php)", "Payment", "app/Services/PaymentService.php"),
        ("● Update(README.md)", "README", "README.md"),
        ("● Read(app/My notes/plan (2).md)", "notes", "app/My notes/plan (2).md"),
        ("● Read(app/User.php · lines 1-20)", "User", "app/User.php"),
        ("● Write(Makefile)", "Make", "Makefile"),
        ("● Write(bin/console)", "console", "bin/console"),
        ("  ⎿  Wrote 31 lines to database/migrations/2026_12_03_retries.php", "retries", "database/migrations/2026_12_03_retries.php"),
        ("I changed `app/User.php` and `.env.example`.", "User", "app/User.php"),
        ("I changed `app/User.php` and `.env.example`.", ".env", ".env.example"),
        ("Run `php artisan test tests/Feature/UserTest.php` now.", "UserTest", "tests/Feature/UserTest.php"),
        ("cat 'docs/My notes/plan.md'", "notes", "docs/My notes/plan.md"),
        ("cat docs/My\\ notes/plan.md", "notes", "docs/My notes/plan.md"),
        ("- [app/User.php](https://example.com)", "User", "app/User.php"),
        ("See (app/User.php).", "User", "app/User.php"),
        ("See app/User.php, app/Order.php and more.", "Order", "app/Order.php"),
        ("The file app/User.php.", "User", "app/User.php"),
        ("src/app/(shop)/[id]/page.tsx", "[id]", "src/app/(shop)/[id]/page.tsx"),
        ("@app/User.php fix this", "User", "app/User.php"),
        ("phpstan --configuration=config/phpstan.neon", "phpstan.neon", "config/phpstan.neon"),
        ("│ /Users/someone/image.png │", "image", "/Users/someone/image.png"),
        ("/Users/someone/My Documents/file.txt", "someone", "/Users/someone/My Documents/file.txt"),
        ("~/Library/Logs", "Logs", "~/Library/Logs"),
        ("/Users/someone/build.sh makes the app.js", "build", "/Users/someone/build.sh"),
        ("../shop/artisan", "artisan", "../shop/artisan"),
    ])
    func aPathInALine(text: String, part: String, path: String) {
        #expect(found(text, below: part) == FileLink(path: path))
    }

    @Test(arguments: [
        ("app/User.php:12: not found", "User"),
        ("app/User.php:12:    private int $tries", "User"),
        ("● app/User.php:12-20 has the reason", "User"),
        ("app/User.php(12,3): error TS2304", "User"),
        ("in app/User.php:12.", "User"),
        ("(app/User.php:12)", "User"),
        ("app/User.php#L12", "User"),
    ])
    func theLineComesWithThePath(text: String, part: String) {
        #expect(found(text, below: part) == FileLink(path: "app/User.php", line: 12))
    }

    @Test(arguments: [
        ("this and/or that", "and/or"),
        ("https://example.com/User.php", "User"),
        ("example.com/page.html", "page"),
        ("open example.com now", "example"),
        ("$user.name is empty", "user"),
        ("◐ medium · /effort", "effort"),
        ("12/22/2026", "22"),
        ("version 1.2.3", "2"),
        ("● Bash(ls)", "ls"),
        ("app/Services/…/User.php", "User"),
        ("app/**/*.php", "app"),
        ("e.g. this", "e.g"),
        ("one  two", "one"),
        ("- [the docs](https://example.com/page.html)", "page"),
    ])
    func eachOtherTextIsNoPath(text: String, part: String) {
        #expect(found(text, below: part) == nil)
    }

    @Test func aFingerNextToThePathFindsNothing() {
        let rows = [TerminalRow(text: "see app/User.php now")]

        #expect(PathInTerminal.find(in: rows, row: 0, column: 1, columns: 80) == nil)
        #expect(PathInTerminal.find(in: rows, row: 0, column: 40, columns: 80) == nil)
        #expect(PathInTerminal.find(in: rows, row: 1, column: 0, columns: 80) == nil)
        #expect(PathInTerminal.find(in: rows, row: 0, column: -1, columns: 80) == nil)
        #expect(PathInTerminal.find(in: rows, row: 0, column: 4, columns: 80) == FileLink(path: "app/User.php"))
        #expect(PathInTerminal.find(in: rows, row: 0, column: 15, columns: 80) == FileLink(path: "app/User.php"))
    }

    @Test func aWideCharacterTakesTwoColumns() {
        let row = TerminalRow(text: "✅ 漢字 app/User.php")

        #expect([0, 1, 2, 3, 4, 5, 6, 7, 8, 100].map(row.offset) == [0, 0, 1, 2, 2, 3, 3, 4, 5, 17])
        #expect(PathInTerminal.find(in: [row], row: 0, column: 8, columns: 80) == FileLink(path: "app/User.php"))
        #expect(PathInTerminal.find(in: [row], row: 0, column: 7, columns: 80) == nil)
    }

    // MARK: - More than one row

    private let long = "app/Services/Payments/Gateways/StripePaymentGateway.php"

    // Claude Code breaks the line itself and starts the next row with spaces.
    @Test(arguments: [(0, 20), (1, 6)])
    func aPathOnTwoRowsOfAProgram(row: Int, column: Int) {
        let rows = [
            TerminalRow(text: "● Update(\(long.prefix(29))"),
            TerminalRow(text: "  \(long.dropFirst(29)))"),
            TerminalRow(text: "  ⎿  Updated with 2 additions"),
        ]

        #expect(PathInTerminal.find(in: rows, row: row, column: column, columns: 40) == FileLink(path: long))
    }

    @Test(arguments: [(0, 20), (1, 3)])
    func aBarePathOnTwoRowsOfAProgram(row: Int, column: Int) {
        let rows = [
            TerminalRow(text: "  \(long.prefix(36))"),
            TerminalRow(text: "  \(long.dropFirst(36)):12 has it"),
        ]

        #expect(PathInTerminal.find(in: rows, row: row, column: column, columns: 40) == FileLink(path: long, line: 12))
    }

    @Test(arguments: [(0, 20), (1, 3)])
    func aPathOnTwoRowsOfTheTerminal(row: Int, column: Int) {
        let rows = [
            TerminalRow(text: String(long.prefix(40)), continues: true),
            TerminalRow(text: String(long.dropFirst(40))),
        ]

        #expect(PathInTerminal.find(in: rows, row: row, column: column, columns: 40) == FileLink(path: long))
    }

    @Test func aPathAtTheEndOfARowDoesNotTakeTheNextWord() {
        let rows = [
            TerminalRow(text: "● The reason is in app/Models/Payment.php"),
            TerminalRow(text: "  and the test shows it."),
        ]

        #expect(PathInTerminal.find(in: rows, row: 0, column: 30, columns: 42) == FileLink(path: "app/Models/Payment.php"))
        #expect(PathInTerminal.find(in: rows, row: 1, column: 3, columns: 42) == nil)
    }

    @Test func twoPathsBelowEachOtherStayTwoPaths() {
        let rows = [
            TerminalRow(text: "app/Models/Payment.php"),
            TerminalRow(text: "app/Models/Order.php"),
        ]

        #expect(PathInTerminal.find(in: rows, row: 0, column: 12, columns: 80) == FileLink(path: "app/Models/Payment.php"))
        #expect(PathInTerminal.find(in: rows, row: 1, column: 12, columns: 80) == FileLink(path: "app/Models/Order.php"))
        #expect(PathInTerminal.find(in: rows, row: 0, column: 12, columns: 22) == FileLink(path: "app/Models/Payment.php"))
        #expect(PathInTerminal.find(in: rows, row: 1, column: 12, columns: 22) == FileLink(path: "app/Models/Order.php"))
    }
}
