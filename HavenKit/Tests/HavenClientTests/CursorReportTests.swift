import Testing
@testable import HavenClient

struct CursorReportTests {
    private func bytes(_ text: String) -> [UInt8] {
        Array(text.utf8)
    }

    @Test func theAnswerGivesTheRowAndTheColumn() {
        let report = CursorReport.find(in: bytes("\u{1B}[12;1R"))

        #expect(report == CursorReport(row: 12, column: 1, otherBytes: []))
    }

    @Test func aKeyBeforeAndAfterTheAnswerIsKept() {
        let report = CursorReport.find(in: bytes("a\u{1B}[A\u{1B}[3;7Rb"))

        #expect(report == CursorReport(row: 3, column: 7, otherBytes: bytes("a\u{1B}[Ab")))
    }

    @Test(arguments: ["", "abc", "\u{1B}[12;1", "\u{1B}[12R", "\u{1B}[;1R", "\u{1B}[A"])
    func otherBytesAreNotAnAnswer(text: String) {
        #expect(CursorReport.find(in: bytes(text)) == nil)
    }
}
