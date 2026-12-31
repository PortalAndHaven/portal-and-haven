import CryptoKit
import Foundation
import HavenLink
import HavenNoise

// The pairing of a Mac with the code of 6 numbers that Haven shows in "Add a device". A Mac has
// no camera for the QR code. So the Mac gets what the QR code holds through an exchange that
// only works with the code.
//
// Each message on the socket has its length before it (`NoiseFrame`).
// 1. The Mac sends one byte for the version, one byte for this kind and 16 random bytes.
// 2. Haven sends 16 random bytes and its share of the exchange.
// 3. The Mac sends its share and its proof that it has the code.
// 4. Haven sends its proof and the encrypted data of the Haven. With a wrong proof of the Mac,
//    Haven closes the connection without an answer.
// The Mac then starts the pairing of a new device on a new connection (`SecureLink`). Its
// pairing code is a key of this exchange.
//
// The code of 6 numbers never goes over the network. The exchange is CPace: one run gives a
// person without the code one guess, and a record of a run gives no way to check a guess later.
package enum CodePairing {
    package static let kind: UInt8 = 3
    package static let codeLength = 6
    package static let nonceLength = 16
    // The lengths of the first three messages, without the length before them.
    package static let openingLength = 2 + nonceLength
    package static let offerLength = nonceLength + CPace.shareLength
    package static let answerLength = CPace.shareLength + CPace.proofLength
    // The last message has the data of the Haven. A longer message is not from a Haven.
    package static let largestResultLength = 4096

    private static let dataKeyName = "Portal and Haven pairing data"
    private static let codeKeyName = "Portal and Haven pairing code"
    private static let checkLength = 16

    // Each of the one million codes has the same chance.
    package static func newCode() -> String {
        var generator = SystemRandomNumberGenerator()
        let number = Int.random(in: 0..<1_000_000, using: &generator)
        let text = String(number)
        return String(repeating: "0", count: codeLength - text.count) + text
    }

    package static func isCode(_ text: String) -> Bool {
        text.utf8.count == codeLength && text.utf8.allSatisfy { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }
    }

    // The two sides mix this into the exchange. So a change of the version or of the kind on the
    // way makes the exchange fail.
    static func channel(version: UInt8 = SecureLink.version) -> [UInt8] {
        Array("Portal and Haven".utf8) + [version, kind]
    }

    // Each side names its role. So a proof of one side is never a proof of the other side.
    static let havenRole = Array("Haven".utf8)
    static let macRole = Array("Mac".utf8)

    static func side(_ role: CPaceSide.Role, code: String, sessionID: [UInt8], channel: [UInt8]) throws -> CPaceSide {
        guard isCode(code) else {
            throw CodePairingError.notValid
        }
        return try CPaceSide(role: role, secret: Array(code.utf8), channel: channel, sessionID: sessionID, associatedData: role == .initiator ? havenRole : macRole)
    }

    // The key encrypts one message only. So the fixed number of the message is safe.
    static func seal(_ data: [UInt8], keys: CPaceKeys, sessionID: [UInt8]) throws -> [UInt8] {
        let box = try ChaChaPoly.seal(data, using: SymmetricKey(data: keys.key(named: dataKeyName)), nonce: ChaChaPoly.Nonce(data: [UInt8](repeating: 0, count: 12)), authenticating: sessionID)
        return Array(box.ciphertext) + Array(box.tag)
    }

    static func open(_ sealed: [UInt8], keys: CPaceKeys, sessionID: [UInt8]) throws -> [UInt8] {
        guard sealed.count >= checkLength else {
            throw CodePairingError.notValid
        }
        let split = sealed.count - checkLength
        let box = try ChaChaPoly.SealedBox(nonce: ChaChaPoly.Nonce(data: [UInt8](repeating: 0, count: 12)), ciphertext: sealed[..<split], tag: sealed[split...])
        return Array(try ChaChaPoly.open(box, using: SymmetricKey(data: keys.key(named: dataKeyName)), authenticating: sessionID))
    }

    static func pairingCode(_ keys: CPaceKeys) -> [UInt8] {
        keys.key(named: codeKeyName)
    }

    static func randomBytes(_ count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    }
}

package enum CodePairingError: Error, Equatable {
    // A message does not have the form of this exchange.
    case notValid
    // The other side does not have the code.
    case wrongCode
}

// What a QR code gives an iPhone, without its pairing code. A Mac gets it through the exchange.
package struct HavenContact: Codable, Equatable, Sendable {
    package var haven: HavenInfo
    package var key: NoisePublicKey
    package var addresses: [HavenAddress]
    package var port: UInt16
    // See `PairingInvitation`.
    package var showsCheckNumber: Bool?
    package var takesCommitment: Bool?
    package var isForAPerson: Bool?

    package init(
        haven: HavenInfo,
        key: NoisePublicKey,
        addresses: [HavenAddress],
        port: UInt16,
        showsCheckNumber: Bool? = nil,
        takesCommitment: Bool? = nil,
        isForAPerson: Bool? = nil
    ) {
        self.haven = haven
        self.key = key
        self.addresses = addresses
        self.port = port
        self.showsCheckNumber = showsCheckNumber
        self.takesCommitment = takesCommitment
        self.isForAPerson = isForAPerson
    }
}

// The side of Haven in the exchange.
package struct CodePairingServer: Sendable {
    private let side: CPaceSide
    private let sessionID: [UInt8]
    // The bytes for the socket after the first message of the Mac.
    package let offer: [UInt8]

    // True for a first message, without its length, that asks for this exchange.
    package static func isAskedFor(by opening: [UInt8]) -> Bool {
        opening.count == CodePairing.openingLength && opening[0] == SecureLink.version && opening[1] == CodePairing.kind
    }

    package init(opening: [UInt8], code: String) throws {
        try self.init(opening: opening, code: code, channel: CodePairing.channel())
    }

    init(opening: [UInt8], code: String, channel: [UInt8]) throws {
        guard Self.isAskedFor(by: opening) else {
            throw CodePairingError.notValid
        }
        let nonce = CodePairing.randomBytes(CodePairing.nonceLength)
        sessionID = Array(opening.dropFirst(2)) + nonce
        side = try CodePairing.side(.initiator, code: code, sessionID: sessionID, channel: channel)
        offer = try NoiseFrame.frame(nonce + side.share)
    }

    // Reads the second message of the Mac, without its length. A Mac that does not have the code
    // gives an error. Then Haven must not answer. With the code, Haven sends `bytes` and takes
    // `pairingCode` as the code of one new device.
    package func result(answer: [UInt8], contact: HavenContact) throws -> (bytes: [UInt8], pairingCode: [UInt8]) {
        guard answer.count == CodePairing.answerLength else {
            throw CodePairingError.notValid
        }
        let share = Array(answer.prefix(CPace.shareLength))
        let keys = try side.keys(otherShare: share, otherAssociatedData: CodePairing.macRole)
        guard keys.accepts(proof: Array(answer.dropFirst(CPace.shareLength))) else {
            throw CodePairingError.wrongCode
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = Array(try encoder.encode(contact))
        let bytes = try NoiseFrame.frame(keys.proof + (try CodePairing.seal(data, keys: keys, sessionID: sessionID)))
        return (bytes, CodePairing.pairingCode(keys))
    }
}

// The side of the Mac in the exchange.
package struct CodePairingClient: Sendable {
    private let code: String
    private let channel: [UInt8]
    private let nonce = CodePairing.randomBytes(CodePairing.nonceLength)
    private var sessionID: [UInt8] = []
    private var keys: CPaceKeys?

    package init(code: String) {
        self.init(code: code, channel: CodePairing.channel())
    }

    init(code: String, channel: [UInt8]) {
        self.code = code
        self.channel = channel
    }

    // The bytes that the Mac sends first.
    package func opening() throws -> [UInt8] {
        try NoiseFrame.frame([SecureLink.version, CodePairing.kind] + nonce)
    }

    // Takes the first answer of Haven, without its length. Gives the bytes that the Mac sends next.
    package mutating func answer(offer: [UInt8]) throws -> [UInt8] {
        guard offer.count == CodePairing.offerLength else {
            throw CodePairingError.notValid
        }
        sessionID = nonce + Array(offer.prefix(CodePairing.nonceLength))
        let side = try CodePairing.side(.responder, code: code, sessionID: sessionID, channel: channel)
        let keys = try side.keys(otherShare: Array(offer.dropFirst(CodePairing.nonceLength)), otherAssociatedData: CodePairing.havenRole)
        self.keys = keys
        return try NoiseFrame.frame(side.share + keys.proof)
    }

    // A Mac has one address for each of its networks and VPNs.
    private static let mostAddresses = 8

    // Takes the last message of Haven, without its length. The Mac that answered must prove that
    // it has the code. A Mac without the code gives an error, and this side keeps nothing.
    package func invitation(result: [UInt8]) throws -> PairingInvitation {
        guard let keys, result.count > CPace.proofLength else {
            throw CodePairingError.notValid
        }
        guard keys.accepts(proof: Array(result.prefix(CPace.proofLength))) else {
            throw CodePairingError.wrongCode
        }
        guard
            let data = try? CodePairing.open(Array(result.dropFirst(CPace.proofLength)), keys: keys, sessionID: sessionID),
            let contact = try? JSONDecoder().decode(HavenContact.self, from: Data(data))
        else {
            throw CodePairingError.notValid
        }
        return PairingInvitation(
            haven: contact.haven,
            key: contact.key,
            // The Mac that answered chooses the list, and Portal tries each address.
            addresses: Array(contact.addresses.filter(\.address.canBeOfAHaven).prefix(Self.mostAddresses)),
            port: contact.port,
            code: Data(CodePairing.pairingCode(keys)).base64EncodedString(),
            showsCheckNumber: contact.showsCheckNumber,
            takesCommitment: contact.takesCommitment,
            isForAPerson: contact.isForAPerson
        )
    }
}
