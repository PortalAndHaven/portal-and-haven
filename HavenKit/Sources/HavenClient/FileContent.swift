import Foundation
import ImageIO
import UniformTypeIdentifiers

// What a file is, by its bytes. The name does not decide: "ts" is TypeScript and also a kind of
// video, and a file such as ".env" or "artisan" has no extension at all.
public enum FileContent: Equatable, Sendable {
    case text(String)
    case image
    // A document or a video for Quick Look, or a file that nothing can show.
    case other

    // Reads the file. A text file of 50 MB takes some time, so this must not run on the main thread.
    public init(of url: URL) {
        guard let bytes = try? Data(contentsOf: url, options: .alwaysMapped) else {
            self = .other
            return
        }
        if let text = FileText.text(of: bytes) {
            self = .text(text)
        } else {
            self = Self.isAStillImage(bytes) ? .image : .other
        }
    }

    // Quick Look plays an image that moves.
    private static func isAStillImage(_ bytes: Data) -> Bool {
        guard
            let source = CGImageSourceCreateWithData(bytes as CFData, nil),
            let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
            type.conforms(to: .image)
        else {
            return false
        }
        return CGImageSourceGetCount(source) == 1 || type != .gif && CGImageSourceGetCount(source) > 0
    }
}

public enum FileText {
    // The first bytes tell enough. A program can write a strange byte far into its log.
    private static let checkedBytes = 8192
    // The bytes of these documents are text too, but nobody wants to read them.
    private static let startsOfDocuments = ["%PDF-", "{\\rtf"].map { Data($0.utf8) }
    private static let marks: [(bytes: [UInt8], encoding: String.Encoding)] = [
        ([0xEF, 0xBB, 0xBF], .utf8),
        ([0xFF, 0xFE, 0, 0], .utf32LittleEndian),
        ([0, 0, 0xFE, 0xFF], .utf32BigEndian),
        ([0xFF, 0xFE], .utf16LittleEndian),
        ([0xFE, 0xFF], .utf16BigEndian),
    ]

    // Nil for bytes that are no text. An empty file is a text with no characters.
    public static func text(of bytes: Data) -> String? {
        guard isText(bytes) else {
            return nil
        }
        for mark in marks where bytes.starts(with: mark.bytes) {
            return String(data: bytes.dropFirst(mark.bytes.count), encoding: mark.encoding)
        }
        // An old text of Windows or of the web. Each byte has a character there, so UTF-8 is first.
        return String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .windowsCP1252) ?? String(data: bytes, encoding: .isoLatin1)
    }

    // A drawing in the form of a text.
    public static func isASVG(_ text: String) -> Bool {
        let start = text.prefix(2000).drop(while: \.isWhitespace)
        let isXML = ["<svg", "<?xml", "<!--", "<!DOCTYPE svg"].contains { start.hasPrefix($0) }
        return isXML && start.contains("<svg")
    }

    // The start of a file is enough for this.
    static func isText(_ bytes: Data) -> Bool {
        guard !startsOfDocuments.contains(where: bytes.starts) else {
            return false
        }
        return marks.contains { bytes.starts(with: $0.bytes) } || bytes.prefix(checkedBytes).allSatisfy(isOfAText)
    }

    // Tab, the ends of a line, a new page and Esc, which starts a color in a log.
    private static func isOfAText(_ byte: UInt8) -> Bool {
        byte >= 0x20 && byte != 0x7F || (0x09...0x0D).contains(byte) || byte == 0x1B
    }

    // MARK: - A line without an end

    // iOS draws each line of a text as one picture. The picture of a line of many thousand characters,
    // as in a file that a tool made small, is too high and stays empty. So such a line gets a mark of its
    // own at some places. The mark is no end of a line for `start(ofLine:in:)`.
    private static let mark: Character = "\u{2029}"
    private static let longestLine = 4000

    public static func forTheScreen(_ text: String) -> String {
        guard hasAVeryLongLine(text) else {
            return text
        }
        var result = ""
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var rest = line
            while let end = rest.index(rest.startIndex, offsetBy: longestLine, limitedBy: rest.endIndex), end != rest.endIndex {
                result += rest[..<end]
                result.append(mark)
                rest = rest[end...]
            }
            result += rest
            // The end of the line itself.
            if rest.endIndex != text.endIndex {
                result.append(text[rest.endIndex])
            }
        }
        return result
    }

    // The text of the file again, for a copy.
    public static func withoutTheMarks(_ text: String) -> String {
        text.replacing(String(mark), with: "")
    }

    private static func hasAVeryLongLine(_ text: String) -> Bool {
        var length = 0
        for byte in text.utf8 {
            length = byte == 0x0A || byte == 0x0D ? 0 : length + 1
            if length > longestLine {
                return true
            }
        }
        return false
    }

    // MARK: - The place of a line

    // The place of the first character of a line, in the units of NSString. The first line is 1. A
    // line after the end gives the start of the last line.
    public static func start(ofLine line: Int, in text: String) -> Int {
        find(line, in: text).start
    }

    // The place of the first character of each line, for the numbers of the lines.
    public static func lineStarts(in text: String) -> [Int] {
        var starts = [0]
        var place = 0
        var isAfterAReturn = false
        for unit in text.utf16 {
            place += 1
            if unit == 0x0A, isAfterAReturn {
                starts[starts.count - 1] = place
            } else if unit == 0x0A || unit == 0x0D {
                starts.append(place)
            }
            isAfterAReturn = unit == 0x0D
        }
        return starts
    }

    // The characters of a line without its end. Nil for a line that the text does not have.
    public static func characters(ofLine line: Int, in text: String) -> Range<Int>? {
        let found = find(line, in: text)
        guard found.number == line else {
            return nil
        }
        let length = text.utf16.dropFirst(found.start).prefix { $0 != 0x0A && $0 != 0x0D }.count
        return found.start..<(found.start + length)
    }

    // The line, or the nearest one that the text has.
    private static func find(_ line: Int, in text: String) -> (number: Int, start: Int) {
        var number = 1
        var start = 0
        var place = 0
        var isAfterAReturn = false
        for unit in text.utf16 {
            guard number < line else {
                break
            }
            place += 1
            if unit == 0x0A, isAfterAReturn {
                start = place
            } else if unit == 0x0A || unit == 0x0D {
                number += 1
                start = place
            }
            isAfterAReturn = unit == 0x0D
        }
        // The "\n" of "\r\n" is still a part of the line before.
        if isAfterAReturn, place < text.utf16.count, text.utf16[text.utf16.index(text.utf16.startIndex, offsetBy: place)] == 0x0A {
            start = place + 1
        }
        return (number, min(start, text.utf16.count))
    }
}

extension Int {
    // The size of a file as Finder shows it: "3 KB" and "1.2 MB".
    public var asFileSize: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        // The formatter has the text "Zero KB" for an empty file.
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(self))
    }
}
