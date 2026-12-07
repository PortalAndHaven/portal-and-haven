import Foundation

// A link that opens a session in Portal on the same Mac, for example portal://session/abcdefgh.
// The Haven app makes the link and Portal reads it. Each pair of apps has its own form. So a link
// of Haven Dev never opens the installed Portal.
public enum PortalLink: Equatable, Sendable {
    case session(SessionID)

    private static let sessionHost = "session"

    public init?(_ url: URL, variant: HavenVariant = .current) {
        guard url.scheme == variant.portalLinkScheme, url.host() == Self.sessionHost else {
            return nil
        }

        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 1, let id = SessionID(parts[0]) else {
            return nil
        }
        self = .session(id)
    }

    public func url(variant: HavenVariant = .current) -> URL {
        switch self {
        case .session(let id):
            var parts = URLComponents()
            parts.scheme = variant.portalLinkScheme
            parts.host = Self.sessionHost
            parts.path = "/\(id.rawValue)"
            return parts.url!
        }
    }

    // A link without a session. macOS uses it to tell if Portal is on this Mac.
    public static func probe(variant: HavenVariant = .current) -> URL {
        var parts = URLComponents()
        parts.scheme = variant.portalLinkScheme
        parts.host = sessionHost
        return parts.url!
    }
}
