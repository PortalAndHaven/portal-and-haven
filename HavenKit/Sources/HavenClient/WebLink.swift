import Foundation

// A browser can add the address of an image that it copies. So a text on the clipboard that is only
// a web link does not win from an image next to it.
public enum WebLink {
    public static func isOnly(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: \.isWhitespace), let scheme = URL(string: text)?.scheme?.lowercased() else {
            return false
        }
        return scheme == "http" || scheme == "https"
    }
}
