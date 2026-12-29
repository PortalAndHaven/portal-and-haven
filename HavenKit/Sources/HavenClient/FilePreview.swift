import Foundation

// The form of a text file that is easier to read than its text. The viewer shows it first.
public enum FilePreview: Equatable, Sendable {
    case markdown(MarkdownPage)
    case table(DelimitedTable)
    case json(JSONTree)
    case html(HTMLPage)

    // A larger file only shows its text, because its preview takes too long or too much memory.
    private static let mostBytesOfMarkdown = 1_000_000
    private static let mostBytesOfATable = 10_000_000
    private static let mostBytesOfJSON = 5_000_000
    private static let mostBytesOfHTML = 10_000_000

    // Nil for a file with no preview. This takes some time for a large file, so it must not run on
    // the main thread.
    public init?(of text: String, fileName: String) {
        let size = text.utf8.count
        let name = fileName.lowercased()
        let fileExtension = name == "composer.lock" ? "json" : (name as NSString).pathExtension
        switch fileExtension {
        case "md", "markdown":
            guard size <= Self.mostBytesOfMarkdown else {
                return nil
            }
            let page = MarkdownPage(text)
            guard !page.blocks.isEmpty else {
                return nil
            }
            self = .markdown(page)
        case "csv", "tsv":
            guard size <= Self.mostBytesOfATable, let table = DelimitedTable(text, isTabSeparated: fileExtension == "tsv") else {
                return nil
            }
            self = .table(table)
        case "json", "geojson", "webmanifest", "har":
            guard size <= Self.mostBytesOfJSON, let tree = JSONTree(text) else {
                return nil
            }
            self = .json(tree)
        case "html", "htm":
            guard size <= Self.mostBytesOfHTML, text.contains(where: { !$0.isWhitespace }) else {
                return nil
            }
            self = .html(HTMLPage(text))
        default:
            return nil
        }
    }
}
