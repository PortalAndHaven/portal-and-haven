import Foundation

// What Portal does with a link that the user clicks in a terminal. The program in the session
// chooses the text and the target of the link. The text can hide the target. A web link and a mail
// link open in the browser or the mail app. There the user sees the target. A link of each other
// kind can make an app do something at once. So Portal asks first, until the user permits that
// kind of link.
public enum TerminalLink: Equatable, Sendable {
    case open(URL)
    case ask(URL, scheme: String)

    private static let schemesThatOpen: Set<String> = ["http", "https", "mailto"]
    // A file link can start a program.
    private static let schemesThatNeverOpen: Set<String> = ["file"]

    // Nil for a text that is no link, and for a link that Portal never opens.
    public init?(_ text: String, permittedSchemes: Set<String>) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), !scheme.isEmpty else {
            return nil
        }
        guard !Self.schemesThatNeverOpen.contains(scheme) else {
            return nil
        }
        guard !Self.schemesThatOpen.contains(scheme), !permittedSchemes.contains(scheme) else {
            self = .open(url)
            return
        }
        self = .ask(url, scheme: scheme)
    }
}
