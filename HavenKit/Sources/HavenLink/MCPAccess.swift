import Foundation

// What the MCP server of Haven lets an AI tool do. The user chooses it in the tab "AI tools" of the
// Haven app. One choice counts for each AI tool on the Mac.
public enum MCPAccess: String, Codable, Sendable, CaseIterable, Comparable {
    case onlyLook = "only_look"
    case lookAndChange = "look_and_change"
    case lookChangeAndRemove = "look_change_and_remove"

    // A choice of a newer version is unknown here. The smallest access is then the safe guess.
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = MCPAccess(rawValue: value) ?? .onlyLook
    }

    public static func < (first: MCPAccess, second: MCPAccess) -> Bool {
        first.rank < second.rank
    }

    private var rank: Int {
        switch self {
        case .onlyLook: 0
        case .lookAndChange: 1
        case .lookChangeAndRemove: 2
        }
    }

    // The names of the drawing "Settings · AI tools".
    public var title: String {
        switch self {
        case .onlyLook: "Only look"
        case .lookAndChange: "Look and change"
        case .lookChangeAndRemove: "Look, change and remove"
        }
    }
}
