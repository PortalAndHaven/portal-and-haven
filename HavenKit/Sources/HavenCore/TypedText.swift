// A text that Haven types into the program of a session: the text of a template, or a text from the
// haven tool.
package enum TypedText {
    // A text of a template or a prompt is much shorter.
    package static let longest = 256 * 1024

    // A control byte in a typed text is a key, such as Escape or Ctrl+C. Only the new line and
    // the tab stay.
    package static func withoutKeys(_ text: [UInt8]) -> [UInt8] {
        text.filter { $0 >= 0x20 && $0 != 0x7F || $0 == 0x0A || $0 == 0x09 }
    }

    private static let pasteStart = Array("\u{1B}[200~".utf8)
    private static let pasteEnd = Array("\u{1B}[201~".utf8)

    // The bytes that a terminal sends for a paste of the text. A program that asked for paste
    // marks gets them. It then reads a new line as a part of the text and not as the Enter key.
    // Without paste marks a tab is the Tab key, which completes a word in a shell. The keeper
    // then types spaces in its place.
    package static func bytes(_ text: [UInt8], withPasteMarks: Bool) -> [UInt8] {
        let lines = text.map { $0 == 0x0A ? 0x0D : $0 }
        guard !withPasteMarks else {
            return pasteStart + lines + pasteEnd
        }
        return lines.flatMap { $0 == 0x09 ? spacesForATab : [$0] }
    }

    private static let spacesForATab = [UInt8](repeating: 0x20, count: 4)
}
