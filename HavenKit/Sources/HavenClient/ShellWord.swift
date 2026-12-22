import Foundation

// A path as the user would type it in a shell: with a backslash before each character that a
// shell can read as something else. A terminal gets the path of a pasted or a dropped file in
// this form. A program such as Claude Code reads it too.
public enum ShellWord {
    private static let charactersWithoutEscape = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-+:@%,="))

    public static func word(for path: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in path.unicodeScalars {
            if !charactersWithoutEscape.contains(scalar) {
                result.append("\\")
            }
            result.append(scalar)
        }
        return String(result)
    }

    // More than one path, as Finder and the terminal engine give them.
    public static func words(for paths: [String]) -> String {
        paths.map(word).joined(separator: " ")
    }
}
