import Foundation
import HavenCore
import HavenLink
import HavenNoise

// The text of the QR code of "Add a device". It is a link, for example
// portal://pair?v=1&haven=...&name=MacBook&key=...&code=...&port=42836&home=192.168.1.20
// The camera of an iPhone opens such a link in Portal. Each pair of apps has its own form of the
// link. So a QR code of Haven Dev never opens the installed Portal.
extension PairingInvitation {
    private static let host = "pair"
    private static let formVersion = "1"

    public func link(variant: HavenVariant = .current) -> URL {
        var parts = URLComponents()
        parts.scheme = variant.portalLinkScheme
        parts.host = Self.host
        parts.queryItems = [
            URLQueryItem(name: "v", value: Self.formVersion),
            URLQueryItem(name: "haven", value: haven.id.uuidString),
            URLQueryItem(name: "name", value: haven.name),
            URLQueryItem(name: "key", value: Self.textForALink(key.text)),
            URLQueryItem(name: "code", value: Self.textForALink(code)),
            URLQueryItem(name: "port", value: String(port)),
        ] + addresses.map { URLQueryItem(name: $0.kind == .homeNetwork ? "home" : "vpn", value: $0.address.description) }
        if showsCheckNumber == true {
            parts.queryItems?.append(URLQueryItem(name: "check", value: "1"))
        }
        if takesCommitment == true {
            parts.queryItems?.append(URLQueryItem(name: "commit", value: "1"))
        }
        if isForAPerson == true {
            parts.queryItems?.append(URLQueryItem(name: "share", value: "1"))
        }
        return parts.url!
    }

    // Nil when the link is not a pairing link of this pair of apps, or when a part is missing.
    public init?(link: URL, variant: HavenVariant = .current) {
        guard
            link.scheme == variant.portalLinkScheme,
            link.host() == Self.host,
            let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems
        else {
            return nil
        }
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }

        guard
            value("v") == Self.formVersion,
            let id = value("haven").flatMap(UUID.init(uuidString:)),
            let name = value("name"),
            let key = value("key").flatMap({ NoisePublicKey(text: Self.textOfALink($0)) }),
            let code = value("code").map(Self.textOfALink),
            let port = value("port").flatMap(UInt16.init)
        else {
            return nil
        }

        let addresses = items.compactMap { item -> HavenAddress? in
            guard let kind = ["home": AddressKind.homeNetwork, "vpn": AddressKind.vpn][item.name], let address = item.value.flatMap(NetworkAddress.init), address.canBeOfAHaven else {
                return nil
            }
            return HavenAddress(kind: kind, address: address)
        }
        self.init(
            haven: HavenInfo(id: id, name: name),
            key: key,
            addresses: addresses,
            port: port,
            code: code,
            showsCheckNumber: value("check") == "1" ? true : nil,
            takesCommitment: value("commit") == "1" ? true : nil,
            isForAPerson: value("share") == "1" ? true : nil
        )
        guard codeBytes != nil, !addresses.isEmpty else {
            return nil
        }
    }

    // Base64 text has the characters + and /. In a link they need an escape, which makes the QR
    // code larger. So the link uses - and _ in their place and has no = at the end.
    private static func textForALink(_ base64: String) -> String {
        base64.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func textOfALink(_ text: String) -> String {
        let base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4)
    }
}
