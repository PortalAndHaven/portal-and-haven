// Checks the signature of an update list, as an installed app does before it reads the list.
// Config/release.sh runs this before it publishes a release.
//
// Usage: swift Config/check-update-list.swift <list> <public key of the app>
//
// The tool of Sparkle for this check uses the private key in the Keychain. An installed app has only
// its public key, so this check uses that one.

import CryptoKit
import Foundation

func stop(_ reason: String) -> Never {
    print("\(reason) Nothing is published.")
    exit(1)
}

guard CommandLine.arguments.count == 3 else {
    stop("Give the update list and the public key.")
}
let file = URL(filePath: CommandLine.arguments[1])
let name = file.lastPathComponent

guard let list = try? Data(contentsOf: file) else {
    stop("\(name) isn't there.")
}
guard let keyBytes = Data(base64Encoded: CommandLine.arguments[2]), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyBytes) else {
    stop("The app has a public key that isn't valid.")
}
guard let mark = list.range(of: Data("<!-- sparkle-signatures:\n".utf8), options: .backwards) else {
    stop("\(name) has no signature.")
}

let content = list[..<mark.lowerBound]
var values: [String: String] = [:]
for line in String(decoding: list[mark.upperBound...], as: UTF8.self).split(separator: "\n") {
    let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
    if parts.count == 2 {
        values[parts[0]] = parts[1]
    }
}

guard let signature = values["edSignature"].flatMap({ Data(base64Encoded: $0) }), values["length"] == String(content.count) else {
    stop("\(name) has a signature that isn't complete.")
}
guard key.isValidSignature(signature, for: content) else {
    stop("\(name) has a signature that doesn't fit the public key of the app.")
}
print("\(name) has a valid signature.")
