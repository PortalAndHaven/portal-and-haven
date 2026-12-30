// Rules for a text that comes from a program or from a different device. A control character can
// change the terminal of a person who prints the text. A character that changes the direction of the
// text can show a different text than the one that is there.
public enum PlainText {
    // A name: on one line and with a maximum length. Empty when nothing is left.
    public static func name(_ text: String, longest: Int) -> String {
        var name = String.UnicodeScalarView()
        // One character can have any number of marks above and below it. So the bytes have a limit too.
        var bytes = 0
        for scalar in text.unicodeScalars {
            guard let scalar = onOneLine(scalar), !(scalar == " " && (name.last ?? " ") == " ") else {
                continue
            }
            guard !scalar.properties.isDefaultIgnorableCodePoint || joins(scalar, after: name.last) else {
                continue
            }
            bytes += UTF8.width(scalar)
            guard bytes <= longest * 4 else {
                break
            }
            name.append(scalar)
        }
        let cut = String(name).prefix(longest)
        return String(cut.reversed().drop { $0 == " " }.reversed())
    }

    // A text of more lines for the terminal of the user. The lines and the tabs stay.
    public static func forATerminal(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isRemovedForATerminal) else {
            return text
        }
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: text.unicodeScalars.lazy.filter { !isRemovedForATerminal($0) })
        return String(kept)
    }

    public static func changesTheDirection(_ scalar: Unicode.Scalar) -> Bool {
        directionChanges.contains(scalar.value)
    }

    private static func isRemovedForATerminal(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control && scalar != "\n" && scalar != "\t"
    }

    // A new line and a tab become a space. Nil for a character that a name cannot have.
    private static func onOneLine(_ scalar: Unicode.Scalar) -> Unicode.Scalar? {
        guard !changesTheDirection(scalar) else {
            return nil
        }
        return switch scalar.properties.generalCategory {
        case .control: scalar.properties.isWhitespace ? " " : nil
        case .lineSeparator, .paragraphSeparator: " "
        default: scalar
        }
    }

    // With a character that nobody sees, two names can look the same. Such a character has a use only after
    // an emoji and in some scripts, such as Persian and Hindi: it joins two characters or chooses their form.
    private static func joins(_ scalar: Unicode.Scalar, after last: Unicode.Scalar?) -> Bool {
        guard let last, last.value >= firstScriptThatJoins else {
            return false
        }
        if joiners.contains(scalar.value) {
            return !joiners.contains(last.value)
        }
        return formsOfAnEmoji.contains(scalar.value) && !last.properties.isDefaultIgnorableCodePoint
    }

    // Latin, Greek and Cyrillic come before it.
    private static let firstScriptThatJoins: UInt32 = 0x0590
    private static let joiners: Set<UInt32> = [0x200C, 0x200D]
    private static let formsOfAnEmoji: Set<UInt32> = [0xFE0E, 0xFE0F]

    // The characters of Unicode that set or change the direction of the text around them.
    private static let directionChanges: Set<UInt32> = Set(0x202A...0x202E).union(0x2066...0x2069).union([0x200E, 0x200F, 0x061C])
}
