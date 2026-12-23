import Foundation
import Testing
@testable import HavenClient

struct CodeTokensTests {
    private func words(_ kind: CodeToken.Kind, in text: String, of fileName: String) throws -> [String] {
        let language = try #require(CodeLanguage(fileName: fileName))
        return CodeTokens.find(in: text, language: language)
            .filter { $0.kind == kind }
            .map { (text as NSString).substring(with: NSRange($0.range)) }
    }

    @Test func aProgramHasItsKeywordsTypesStringsNumbersAndComments() throws {
        let text = """
        <?php

        final class PaymentService
        {
            private const MAX_RETRIES = 3;

            // A gateway can be down for a moment.
            public function charge(Order $order): Payment
            {
                if ($order->status === 'paid') {
                    return new Payment($this->total(1.5));
                }
            }
        }
        """

        #expect(try words(.keyword, in: text, of: "PaymentService.php") == ["<?php", "final", "class", "private", "const", "public", "function", "if", "return", "new"])
        #expect(try words(.type, in: text, of: "PaymentService.php") == ["PaymentService", "Order", "Payment", "Payment"])
        #expect(try words(.string, in: text, of: "PaymentService.php") == ["'paid'"])
        #expect(try words(.number, in: text, of: "PaymentService.php") == ["MAX_RETRIES", "3", "1.5"])
        #expect(try words(.comment, in: text, of: "PaymentService.php") == ["// A gateway can be down for a moment."])
    }

    // `$class` and `$new` are variables with the name of a keyword.
    @Test func aVariableIsNoKeyword() throws {
        #expect(try words(.keyword, in: "$class = $new;", of: "a.php") == [])
    }

    @Test(arguments: [
        ("a.swift", "let a = \"\"\"\none \"two\"\n\"\"\"; b", ["\"\"\"\none \"two\"\n\"\"\""]),
        ("a.ts", "`a ${b}\nc` 'd\\'e'", ["`a ${b}\nc`", "'d\\'e'"]),
        ("a.py", "f\"a\" + rb'c' + '''d\ne'''", ["f\"a\"", "rb'c'", "'''d\ne'''"]),
        ("a.go", "`a\\` + \"b\"", ["`a\\`", "\"b\""]),
        ("a.rs", "fn f<'a>(x: &'a str) { \"b\" }", ["\"b\""]),
        ("a.sql", "where a = 'it''s'", ["'it'", "'s'"]),
    ])
    func eachLanguageHasItsOwnStrings(fileName: String, text: String, strings: [String]) throws {
        #expect(try words(.string, in: text, of: fileName) == strings)
    }

    @Test func aStringWithNoEndStopsAtTheEndOfItsLine() throws {
        #expect(try words(.keyword, in: "let a = \"one\nlet b = 2", of: "a.swift") == ["let", "let"])
    }

    @Test(arguments: [
        ("a.php", "#[Attribute]\n# one\n$a; // two", ["# one", "// two"]),
        ("a.sh", "echo $# ${#a} # one", ["# one"]),
        ("a.ts", "fetch(https://a.test) /* one\ntwo */", ["/* one\ntwo */"]),
        ("a.sql", "select 1 -- one", ["-- one"]),
        ("a.html", "<b>x</b><!-- one\n<i> -->", ["<!-- one\n<i> -->"]),
    ])
    func aCommentStartsOnlyWhereItsLanguageStartsOne(fileName: String, text: String, comments: [String]) throws {
        #expect(try words(.comment, in: text, of: fileName) == comments)
    }

    @Test func theKeywordsOfSQLHaveNoCase() throws {
        #expect(try words(.keyword, in: "SELECT id from Payments", of: "a.sql") == ["SELECT", "from"])
        #expect(try words(.type, in: "SELECT id from Payments", of: "a.sql") == [])
    }

    @Test func aRangeOfNumbersIsTwoNumbers() throws {
        #expect(try words(.number, in: "0..<30, 1_000, 0xFF, 2.5", of: "a.swift") == ["0", "30", "1_000", "0xFF", "2.5"])
    }

    @Test func aTagHasItsNameItsAttributesAndTheirValues() throws {
        let text = "<!DOCTYPE html>\n<a class=\"big\" :href='x'>5 < 6 isn't</a><br/>"

        #expect(try words(.keyword, in: text, of: "a.html") == ["<!DOCTYPE", ">", "<a", ">", "</a", ">", "<br", "/>"])
        #expect(try words(.type, in: text, of: "a.html") == ["html", "class", ":href"])
        #expect(try words(.string, in: text, of: "a.html") == ["\"big\"", "'x'"])
    }

    @Test func aFileOfSettingsHasItsNamesAndValues() throws {
        let text = "# one\n[server]\nports:\n  - start: 09:41\n    name: \"a b\" # two\n    note: don't\n    on: true\nKEY=a=b"

        #expect(try words(.type, in: text, of: "a.yml") == ["ports", "start", "name", "note", "on", "KEY"])
        #expect(try words(.comment, in: text, of: "a.yml") == ["# one", "# two"])
        #expect(try words(.string, in: text, of: "a.yml") == ["\"a b\""])
        #expect(try words(.keyword, in: text, of: "a.yml") == ["[server]", "true"])
        #expect(try words(.number, in: text, of: "a.yml") == ["09", "41"])
    }

    @Test func aKeyOfJSONIsNoString() throws {
        let text = "{\"id\" : \"evt\", \"live\": false, \"n\": [1, \"a\"]}"

        #expect(try words(.type, in: text, of: "a.json") == ["\"id\"", "\"live\"", "\"n\""])
        #expect(try words(.string, in: text, of: "a.json") == ["\"evt\"", "\"a\""])
        #expect(try words(.keyword, in: text, of: "a.json") == ["false"])
    }

    @Test func theTextOfMarkdownHasItsHeadingsAndItsCode() throws {
        let text = "# One\nuse `a` and `b\n```php\n# two\n```\n> three"

        #expect(try words(.keyword, in: text, of: "a.md") == ["# One"])
        #expect(try words(.string, in: text, of: "a.md") == ["`a`", "```php", "# two", "```"])
        #expect(try words(.comment, in: text, of: "a.md") == ["> three"])
    }

    @Test func aPatchHasItsNewAndItsOldLines() throws {
        let text = "@@ -1 +1 @@\n-old\n+new\n same"

        #expect(try words(.removal, in: text, of: "a.diff") == ["-old"])
        #expect(try words(.string, in: text, of: "a.diff") == ["+new"])
        #expect(try words(.type, in: text, of: "a.diff") == ["@@ -1 +1 @@"])
    }

    @Test(arguments: ["laravel.log", "notes.txt", "LICENSE", "a", ".hidden"])
    func aTextWithNoLanguageHasNoColors(fileName: String) {
        #expect(CodeLanguage(fileName: fileName) == nil)
    }

    @Test(arguments: [("Dockerfile", CodeLanguage.dockerfile), (".env.example", .settings), ("artisan", .php), ("welcome.blade.php", .markup), ("index.php", .php), ("composer.lock", .json), ("A.SWIFT", .swift)])
    func aNameGivesItsLanguage(fileName: String, language: CodeLanguage) {
        #expect(CodeLanguage(fileName: fileName) == language)
    }

    @Test(arguments: ["a.php", "a.swift", "a.py", "a.html", "a.yml", "a.md", "a.diff", "a.json", "a.sh"])
    func eachTokenIsInsideTheTextAndAfterTheOneBefore(fileName: String) throws {
        let language = try #require(CodeLanguage(fileName: fileName))
        let pieces = ["\"", "'", "`", "/*", "*/", "//", "#", "<", ">", "<!--", "-->", "\\", "\n", "\r\n", "a", "class", "9", ".", ":", "=", "[", " ", "日本", "👍", "```", "-", "@", "$", "\"\"\""]
        var generator = SystemRandomNumberGenerator()

        for _ in 0..<300 {
            let text = (0..<40).map { _ in pieces.randomElement(using: &generator) ?? "" }.joined()
            var end = 0
            for token in CodeTokens.find(in: text, language: language) {
                #expect(token.range.lowerBound >= end && !token.range.isEmpty, "\(text.debugDescription)")
                end = token.range.upperBound
            }
            #expect(end <= text.utf16.count, "\(text.debugDescription)")
        }
    }
}
