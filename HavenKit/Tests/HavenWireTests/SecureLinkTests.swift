import Foundation
import Testing
@testable import HavenNoise
@testable import HavenWire

struct SecureLinkTests {
    private let haven = NoisePrivateKey()
    private let device = NoisePrivateKey()

    private func opening(_ client: inout SecureLinkClient) throws -> [UInt8] {
        Array(try client.opening().dropFirst(NoiseFrame.lengthBytes))
    }

    @Test func aDeviceAndHavenGetTheSameConnection() throws {
        var client = try SecureLinkClient(key: device, haven: haven.publicKey)
        let opening = try opening(&client)
        let kind = try #require(SecureLinkServer.kind(ofOpening: opening))
        var server = try SecureLinkServer(opening: opening, kind: kind, key: haven)
        let answer = try server.answer()
        var deviceSide = try client.finish(answer: Array(answer.bytes.dropFirst(NoiseFrame.lengthBytes)))
        var havenSide = answer.transport

        let toHaven = try havenSide.open(Array(try deviceSide.seal([1, 2, 3]).dropFirst(NoiseFrame.lengthBytes)))
        let toDevice = try deviceSide.open(Array(try havenSide.seal([4, 5]).dropFirst(NoiseFrame.lengthBytes)))

        #expect(kind == .device)
        #expect(opening.count == SecureLink.openingLength)
        #expect(answer.bytes.count == NoiseFrame.lengthBytes + SecureLink.answerLength)
        #expect(server.device == device.publicKey)
        #expect(toHaven == [1, 2, 3])
        #expect(toDevice == [4, 5])
    }

    @Test func aNewDeviceWithTheCodeGetsAConnection() throws {
        let code = SecureLink.newCode()
        var client = try SecureLinkClient(key: device, haven: haven.publicKey, code: code)
        let opening = try opening(&client)
        let kind = try #require(SecureLinkServer.kind(ofOpening: opening))

        var server = try SecureLinkServer(opening: opening, kind: kind, key: haven, code: code)
        let answer = try server.answer()

        #expect(kind == .pairing)
        #expect(server.device == device.publicKey)
        #expect(throws: Never.self) {
            _ = try client.finish(answer: Array(answer.bytes.dropFirst(NoiseFrame.lengthBytes)))
        }
    }

    @Test func aNewDeviceWithADifferentCodeIsRefused() throws {
        var client = try SecureLinkClient(key: device, haven: haven.publicKey, code: SecureLink.newCode())
        let opening = try opening(&client)

        #expect(throws: NoiseError.decryptionFailed) {
            _ = try SecureLinkServer(opening: opening, kind: .pairing, key: haven, code: SecureLink.newCode())
        }
    }

    @Test func aDeviceCannotSayThatItIsNewToSkipTheCheckOfItsKey() throws {
        var client = try SecureLinkClient(key: device, haven: haven.publicKey)
        var opening = try opening(&client)
        opening[1] = SecureLink.Kind.pairing.rawValue

        #expect(throws: NoiseError.self) {
            _ = try SecureLinkServer(opening: opening, kind: .pairing, key: haven, code: SecureLink.newCode())
        }
    }

    @Test func aNewDeviceCannotSayThatHavenKnowsItToSkipTheCode() throws {
        var client = try SecureLinkClient(key: device, haven: haven.publicKey, code: SecureLink.newCode())
        var opening = try opening(&client)
        opening[1] = SecureLink.Kind.device.rawValue

        #expect(throws: NoiseError.self) {
            _ = try SecureLinkServer(opening: opening, kind: .device, key: haven)
        }
    }

    @Test func aFirstMessageForADifferentHavenIsRefused() throws {
        var client = try SecureLinkClient(key: device, haven: NoisePrivateKey().publicKey)
        let opening = try opening(&client)

        #expect(throws: NoiseError.decryptionFailed) {
            _ = try SecureLinkServer(opening: opening, kind: .device, key: haven)
        }
    }

    @Test func aFirstMessageOfADifferentVersionOrLengthHasNoKind() throws {
        var client = try SecureLinkClient(key: device, haven: haven.publicKey)
        let opening = try opening(&client)
        var otherVersion = opening
        otherVersion[0] = SecureLink.version + 1
        var otherKind = opening
        otherKind[1] = 9

        #expect(SecureLinkServer.kind(ofOpening: otherVersion) == nil)
        #expect(SecureLinkServer.kind(ofOpening: otherKind) == nil)
        #expect(SecureLinkServer.kind(ofOpening: Array(opening.dropLast())) == nil)
        #expect(SecureLinkServer.kind(ofOpening: opening + [0]) == nil)
        #expect(SecureLinkServer.kind(ofOpening: []) == nil)
    }

    @Test func theAnswerOfADifferentHavenIsRefused() throws {
        var client = try SecureLinkClient(key: device, haven: haven.publicKey)
        _ = try opening(&client)
        let other = NoisePrivateKey()
        var otherClient = try SecureLinkClient(key: device, haven: other.publicKey)
        var otherServer = try SecureLinkServer(opening: try opening(&otherClient), kind: .device, key: other)
        let answer = try otherServer.answer()

        #expect(throws: NoiseError.decryptionFailed) {
            _ = try client.finish(answer: Array(answer.bytes.dropFirst(NoiseFrame.lengthBytes)))
        }
    }

    @Test func eachCodeIsDifferentAndHasTheLengthOfAKey() {
        let first = SecureLink.newCode()
        let second = SecureLink.newCode()

        #expect(first.count == SecureLink.codeLength)
        #expect(first != second)
    }
}
