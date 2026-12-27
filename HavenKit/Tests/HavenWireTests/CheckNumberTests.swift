import Foundation
import Testing
@testable import HavenNoise
@testable import HavenWire

struct CheckNumberTests {
    // The hash of the two ends of one connection of a new device.
    private func hashes() throws -> (device: [UInt8], haven: [UInt8]) {
        let haven = NoisePrivateKey()
        let code = SecureLink.newCode()
        var client = try SecureLinkClient(key: NoisePrivateKey(), haven: haven.publicKey, code: code)
        let opening = Array(try client.opening().dropFirst(NoiseFrame.lengthBytes))
        var server = try SecureLinkServer(opening: opening, kind: .pairing, key: haven, code: code)
        let answer = try server.answer()
        let ofTheDevice = try client.finish(answer: Array(answer.bytes.dropFirst(NoiseFrame.lengthBytes)))
        return (ofTheDevice.handshakeHash, answer.transport.handshakeHash)
    }

    @Test func theTwoEndsOfAConnectionHaveTheSameNumber() throws {
        let hashes = try hashes()

        #expect(CheckNumber(handshakeHash: hashes.device) == CheckNumber(handshakeHash: hashes.haven))
    }

    @Test func twoConnectionsHaveDifferentNumbers() throws {
        let first = CheckNumber(handshakeHash: try hashes().haven)
        let second = CheckNumber(handshakeHash: try hashes().haven)

        #expect(first != second)
    }

    // An older and a newer version of the two apps must show the same number.
    @Test func theNumberOfAHashNeverChanges() {
        let number = CheckNumber(handshakeHash: Array(0..<32))

        #expect(number.rawValue == "63419300")
    }

    @Test func aNumberHasTwoGroupsOfFourDigits() throws {
        let number = try #require(CheckNumber(rawValue: "00419375"))

        #expect(number.parts.0 == "0041")
        #expect(number.parts.1 == "9375")
    }

    @Test(arguments: ["", "4821937", "482193750", "4821937a", "4821 937", "٤٨٢١٩٣٧٥"])
    func aTextWithoutEightDigitsIsNoNumber(_ text: String) {
        #expect(CheckNumber(rawValue: text) == nil)
    }
}
