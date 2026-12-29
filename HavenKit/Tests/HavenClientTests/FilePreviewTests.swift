import Foundation
import Testing
@testable import HavenClient

struct DelimitedTableTests {
    @Test func theFirstRowGivesTheNames() throws {
        let table = try #require(DelimitedTable("id,customer,amount\n9101,Acme Travel,48.00\n9102,Northwind,\"1,240.00\"\n"))

        #expect(table.columns.map(\.name) == ["id", "customer", "amount"])
        #expect(table.columns.map(\.isAtTheRight) == [false, false, true])
        #expect(table.rows == [["9101", "Acme Travel", "48.00"], ["9102", "Northwind", "1,240.00"]])
    }

    @Test func aCellInQuotesCanHaveEachCharacter() throws {
        let table = try #require(DelimitedTable("a,b\r\n\"one\r\ntwo\",\"say \"\"hi\"\", ok\"\r\n\"\",x\r\n"))

        #expect(table.rows == [["one\r\ntwo", "say \"hi\", ok"], ["", "x"]])
    }

    @Test(arguments: ["a;b\n1,5;2", "a\tb\n1,5\t2", "a|b\n1,5|2"])
    func theFirstRowTellsTheSeparator(text: String) throws {
        #expect(try #require(DelimitedTable(text)).rows == [["1,5", "2"]])
    }

    @Test func aTableWithNoNamesGetsTheNumbersOfItsColumns() throws {
        let table = try #require(DelimitedTable("9101,Acme\n9102,Northwind"))

        #expect(table.columns.map(\.name) == ["1", "2"])
        #expect(table.rows.count == 2)
    }

    @Test func aShortRowAndALongRowStayAsTheyAre() throws {
        let table = try #require(DelimitedTable("a,b\n1\n1,2,3"))

        #expect(table.columns.map(\.name) == ["a", "b", ""])
        #expect(table.rows == [["1"], ["1", "2", "3"]])
    }

    @Test func aDateIsNoNumber() throws {
        #expect(try #require(DelimitedTable("a,b\n2026-12-22,-5%")).columns.map(\.isAtTheRight) == [false, true])
    }

    @Test(arguments: ["", "one", "one\ntwo", "a,b"])
    func aTextWithNoTableGivesNone(text: String) {
        #expect(DelimitedTable(text) == nil)
    }
}

struct JSONTreeTests {
    private static let text = "{\"id\": \"evt \\\"1\\\"\", \"live\": false, \"payment\": {\"amount\": 3595, \"card\": {}}, \"tries\": [{\"at\": 1.5e3}, null]}"

    @Test func theRowsHaveTheOrderOfTheFile() throws {
        let rows = try #require(JSONTree(Self.text)).rows

        #expect(rows.map(\.key) == ["id", "live", "payment", "amount", "card", "tries", "0", "at", "1"])
        #expect(rows.map(\.level) == [0, 0, 0, 1, 1, 0, 1, 2, 1])
        #expect(rows.map(\.value) == ["\"evt \\\"1\\\"\"", "false", "", "3595", "", "", "", "1.5e3", "null"])
        #expect(rows.map(\.kind) == [.string, .word, .items(2), .number, .items(0), .items(2), .items(1), .number, .word])
    }

    @Test func aClosedRowHidesEverythingInIt() throws {
        let tree = try #require(JSONTree(Self.text))
        let payment = try #require(tree.rows.first { $0.key == "payment" })
        let first = try #require(tree.rows.first { $0.key == "0" })

        #expect(tree.visibleRows(closed: []).count == 9)
        #expect(tree.visibleRows(closed: [payment.id, first.id]).map(\.key) == ["id", "live", "payment", "tries", "0", "1"])
    }

    @Test func aLargeFileOpensWithItsFirstLevelOnly() throws {
        let items = (0..<150).map { "{\"id\": \($0)}" }.joined(separator: ",")
        let tree = try #require(JSONTree("{\"data\": [\(items)], \"next\": null}"))

        #expect(tree.visibleRows(closed: tree.closedAtFirst).map(\.key) == ["data", "next"])
        #expect(try #require(JSONTree(Self.text)).closedAtFirst.isEmpty)
    }

    @Test func aKeyWithAnEscapeShowsItsCharacter() throws {
        #expect(try #require(JSONTree("{\"caf\\u00e9\": 1}")).rows.map(\.key) == ["café"])
    }

    @Test(arguments: ["", "{}", "[]", "5", "\"a\"", "{\"a\": 1,}", "{a: 1}", "{\"a\": 1} x", "// one\n{\"a\": 1}", "{\"a\": tru}", "[1", "{\"a\": \"b", "{\"a\\"])
    func aTextWithNoTreeGivesNone(text: String) {
        #expect(JSONTree(text) == nil)
    }

    @Test func aVeryDeepFileGivesNoTree() {
        let depth = 100_000

        #expect(JSONTree(String(repeating: "[", count: depth) + "1" + String(repeating: "]", count: depth)) == nil)
    }
}

struct MarkdownPageTests {
    private func words(_ block: MarkdownPage.Block) -> String {
        switch block.content {
        case .heading(_, let text), .text(let text): String(text.characters)
        case .code(let code, _): code
        case .table, .line: ""
        }
    }

    @Test func aPageHasItsBlocksFromTopToBottom() {
        let page = MarkdownPage("# One\n\nTwo\nthree  \nfour\n\n---\n\n```php\na();\n\nb();\n```\n\n> five")

        #expect(page.blocks.map(words) == ["One", "Two three\nfour", "", "a();\n\nb();", "five"])
        #expect(page.blocks.map(\.isQuote) == [false, false, false, false, true])
        #expect(page.blocks[2].content == .line)
        #expect(page.blocks[3].content == .code("a();\n\nb();", language: "php"))
        #expect(page.blocks.map(\.id) == [0, 1, 2, 3, 4])
    }

    @Test func eachItemOfAListHasItsMarkerAndItsLevel() {
        let page = MarkdownPage("3. One\n   - two\n\n     three\n4. Four\n\n- [x] Five\n- [ ] Six\n- [link](https://a.test)")

        #expect(page.blocks.map(words) == ["One", "two", "three", "Four", "Five", "Six", "link"])
        #expect(page.blocks.map(\.marker) == [.number(3), .bullet, nil, .number(4), .task(isDone: true), .task(isDone: false), .bullet])
        #expect(page.blocks.map(\.listLevel) == [1, 2, 2, 1, 1, 1, 1])
    }

    @Test func aTableKeepsItsColumnsAndItsEmptyCells() throws {
        let page = MarkdownPage("| Try | Wait | Note |\n|----:|:---:|---|\n| 1 | a **b** | c |\n| 2 | | d |\n| | | |\n\n| Next |\n|---|\n| 1 |")

        guard case .table(let table) = page.blocks[0].content else {
            Issue.record("The first block is no table.")
            return
        }
        #expect(page.blocks.count == 2)
        #expect(table.columns == [.right, .center, .left])
        #expect(table.header.map { String($0.characters) } == ["Try", "Wait", "Note"])
        #expect(table.rows.prefix(2).map { $0.map { String($0.characters) } } == [["1", "a b", "c"], ["2", "", "d"]])
    }

    @Test func aTextKeepsItsFormAndOnlyALinkToTheWeb() throws {
        let page = MarkdownPage("**a** _b_ `c` ~~d~~ [e](https://a.test) [f](javascript:g) [h](docs/i.md)")

        guard case .text(let text) = page.blocks[0].content else {
            Issue.record("The first block is no text.")
            return
        }
        let forms = text.runs.compactMap(\.inlinePresentationIntent)
        #expect(forms == [.stronglyEmphasized, .emphasized, .code, .strikethrough])
        #expect(text.runs.compactMap(\.link).map(\.absoluteString) == ["https://a.test"])
    }

    @Test func onlyTheWordsOfHTMLShow() {
        let page = MarkdownPage("<p align=\"center\">\n<img src=\"a.png\">\n</p>\n\n<!-- one -->\n\n<details>\n<summary>Two</summary>\n</details>\n\nThree<br>four <b>five</b> ![six](a.png)")

        #expect(page.blocks.map(words) == ["Two", "Three\nfour five six"])
    }

    @Test func theSettingsAtTheStartAreNoMarkdown() {
        let page = MarkdownPage("---\nname: one\ntext: two\n---\n# Three")

        #expect(page.blocks.map(words) == ["name: one\ntext: two", "Three"])
        #expect(page.blocks[0].content == .code("name: one\ntext: two", language: "yaml"))
        #expect(page.blocks.map(\.id) == [0, 1])
        #expect(MarkdownPage("---\n\nOne: two\n\n---").blocks.map(\.content).first == .line)
    }
}

struct FilePreviewTests {
    @Test(arguments: [("README.md", "# One"), ("a.CSV", "a,b\n1,2"), ("a.tsv", "a\tb\n1\t2"), ("a.json", "{\"a\": 1}"), ("composer.lock", "{\"a\": 1}"), ("report.html", "<h1>One</h1>"), ("a.HTM", "One")])
    func aFileOfAKnownKindHasAPreview(name: String, text: String) {
        #expect(FilePreview(of: text, fileName: name) != nil)
    }

    @Test(arguments: [("a.php", "<?php"), ("a.txt", "# One"), ("a.json", "// no\n{}"), ("a.csv", "one"), ("a.md", ""), ("md", "# One\n"), ("yarn.lock", "{\"a\": 1}"), ("a.html", " \n"), ("a.vue", "<h1>One</h1>")])
    func eachOtherFileOnlyHasItsText(name: String, text: String) {
        #expect(FilePreview(of: text, fileName: name) == nil)
    }

    @Test func aVeryLargeFileOnlyHasItsText() {
        #expect(FilePreview(of: String(repeating: "one two\n\n", count: 200_000), fileName: "a.md") == nil)
    }
}
