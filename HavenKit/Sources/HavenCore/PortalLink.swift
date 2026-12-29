import Foundation

// A link that opens a session in Portal on the same Mac, for example portal://session/abcdefgh.
// The Haven app makes the link and Portal reads it. Each pair of apps has its own form. So a link
// of Haven Dev never opens the installed Portal.
public enum PortalLink: Equatable, Sendable {
    case session(SessionID)
    // Portal looks for an update. The Haven app opens it when Portal is too old for this Haven.
    case checkForUpdates
    // Portal on an iPhone or an iPad asks if it can show its demo. Portal for the Mac has no demo.
    case demo

    private static let sessionHost = "session"
    private static let updatesHost = "check-for-updates"
    private static let demoHost = "demo"

    public init?(_ url: URL, variant: HavenVariant = .current) {
        guard url.scheme == variant.portalLinkScheme else {
            return nil
        }

        let parts = url.pathComponents.filter { $0 != "/" }
        if url.host() == Self.updatesHost, parts.isEmpty {
            self = .checkForUpdates
            return
        }
        if url.host() == Self.demoHost, parts.isEmpty {
            self = .demo
            return
        }
        guard url.host() == Self.sessionHost else {
            return nil
        }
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
        case .checkForUpdates:
            return Self.url(of: Self.updatesHost, variant)
        case .demo:
            return Self.url(of: Self.demoHost, variant)
        }
    }

    private static func url(of host: String, _ variant: HavenVariant) -> URL {
        var parts = URLComponents()
        parts.scheme = variant.portalLinkScheme
        parts.host = host
        return parts.url!
    }

    // A link without a session. macOS uses it to tell if Portal is on this Mac.
    public static func probe(variant: HavenVariant = .current) -> URL {
        url(of: sessionHost, variant)
    }
}
