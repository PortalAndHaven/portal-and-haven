import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import HavenClient

struct FileContentTests {
    private func file(_ name: String, _ bytes: Data) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try bytes.write(to: url)
        return url
    }

    private func image(_ type: UTType, frames: Int = 1) throws -> Data {
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let bytes = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(bytes, type.identifier as CFString, frames, nil))
        for _ in 0..<frames {
            CGImageDestinationAddImage(destination, image, nil)
        }
        #expect(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    @Test(arguments: ["User.php", "main.ts", "App.vue", ".env", "notes.md", "artisan", "image.png", "movie.mp4"])
    func aTextIsATextWithEachName(name: String) throws {
        let url = try file(name, Data("<?php\n\n\treturn 'é';\r\n".utf8))

        #expect(FileContent(of: url) == .text("<?php\n\n\treturn 'é';\r\n"))
    }

    @Test(arguments: [UTType.png, .jpeg, .gif, .heic, .tiff])
    func anImageIsAnImageWithEachName(type: UTType) throws {
        #expect(FileContent(of: try file("upload", try image(type))) == .image)
        #expect(FileContent(of: try file("notes.txt", try image(type))) == .image)
    }

    @Test func aGIFThatMovesAndADocumentAreForQuickLook() throws {
        #expect(FileContent(of: try file("a.gif", try image(.gif, frames: 3))) == .other)
        #expect(FileContent(of: try file("a.pdf", Data("%PDF-1.7\nonly text here\n".utf8))) == .other)
        #expect(FileContent(of: try file("a.rtf", Data("{\\rtf1 text}".utf8))) == .other)
        #expect(FileContent(of: try file("a.bin", Data([1, 2, 3, 0, 255]))) == .other)
        #expect(FileContent(of: URL(filePath: "/nothing/here")) == .other)
    }

    @Test(arguments: [
        ("<svg xmlns=\"http://www.w3.org/2000/svg\"/>", true),
        ("\n<?xml version=\"1.0\"?>\n<!-- a comment -->\n<svg/>", true),
        ("<!DOCTYPE html><html><svg/></html>", false),
        ("<?xml version=\"1.0\"?><plist/>", false),
        ("Write <svg> in the file.", false),
    ])
    func onlyADrawingIsAnSVG(text: String, isASVG: Bool) {
        #expect(FileText.isASVG(text) == isASVG)
    }

    @Test func aMarkAtTheStartTellsTheEncoding() {
        let text = "één\n"

        for (mark, encoding) in [([0xEF, 0xBB, 0xBF], .utf8), ([0xFF, 0xFE], .utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian), ([0xFF, 0xFE, 0, 0], .utf32LittleEndian)] as [([UInt8], String.Encoding)] {
            #expect(FileText.text(of: Data(mark) + text.data(using: encoding)!) == text)
        }
    }

    @Test func anOldTextOfWindowsIsAText() {
        #expect(FileText.text(of: Data([0x63, 0x61, 0x66, 0xE9, 0x20, 0x80])) == "café €")
        #expect(FileText.text(of: Data([0x61, 0x81])) != nil)
    }

    @Test func anEmptyFileAndALogWithColorsAreTexts() {
        #expect(FileText.text(of: Data()) == "")
        #expect(FileText.text(of: Data("\u{1B}[31merror\u{1B}[0m\n".utf8)) == "\u{1B}[31merror\u{1B}[0m\n")
        #expect(FileText.text(of: Data("a\0b".utf8)) == nil)
    }

    @Test func aLineWithoutAnEndGetsMarksThatACopyDoesNotHave() {
        let long = String(repeating: "é", count: 9000)
        let text = "a\r\n\(long)\n\nb"

        let shown = FileText.forTheScreen(text)

        #expect(shown != text)
        #expect(shown.split(whereSeparator: \.isNewline).allSatisfy { $0.count <= 4000 })
        #expect(FileText.withoutTheMarks(shown) == text)
        #expect((shown as NSString).substring(from: FileText.start(ofLine: 4, in: shown)) == "b")
        #expect(FileText.forTheScreen("a\nb\n") == "a\nb\n")
        #expect(FileText.forTheScreen(String(repeating: "a", count: 4000)).count == 4000)
    }

    @Test(arguments: [
        ("a\nb\nc", 1, 0), ("a\nb\nc", 2, 2), ("a\nb\nc", 3, 4), ("a\nb\nc", 9, 4), ("a\nb\nc", 0, 0), ("a\nb\nc", -1, 0),
        ("a\r\nb\r\nc", 2, 3), ("a\r\nb\r\nc", 3, 6), ("a\rb\rc", 3, 4), ("", 5, 0), ("a\n", 2, 2), ("🙂\nb", 2, 3), ("a\n\nb", 3, 3),
    ])
    func theStartOfALine(text: String, line: Int, start: Int) {
        #expect(FileText.start(ofLine: line, in: text) == start)
    }

    @Test(arguments: [
        ("one\ntwo\nthree", 2, 4..<7), ("one\r\ntwo\r\n", 2, 5..<8), ("one\ntwo", 2, 4..<7), ("🙂\nb", 1, 0..<2), ("a\n\nb", 2, 2..<2),
        ("a\nb", 3, nil), ("a\nb", 0, nil), ("", 1, 0..<0),
    ] as [(String, Int, Range<Int>?)])
    func theCharactersOfALineAreWithoutItsEnd(text: String, line: Int, characters: Range<Int>?) {
        #expect(FileText.characters(ofLine: line, in: text) == characters)
    }

    @Test(arguments: [
        ("", [0]), ("a", [0]), ("a\nb\n", [0, 2, 4]), ("a\r\nb\r\n", [0, 3, 6]), ("a\rb\r", [0, 2, 4]), ("\r\r\n\n", [0, 1, 3, 4]), ("🙂\nb", [0, 3]),
    ])
    func eachLineHasItsStart(text: String, starts: [Int]) {
        #expect(FileText.lineStarts(in: text) == starts)
        #expect(starts.indices.map { FileText.start(ofLine: $0 + 1, in: text) } == starts)
    }

    @Test func theMarksOfALongLineAreNoEndOfTheLine() {
        let shown = FileText.forTheScreen("a\n\(String(repeating: "b", count: 9000))\nc")

        #expect(FileText.characters(ofLine: 2, in: shown) == 2..<9004)
        #expect(FileText.characters(ofLine: 3, in: shown) == 9005..<9006)
        #expect(FileText.lineStarts(in: shown) == [0, 2, 9005])
    }
}
