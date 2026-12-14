import Foundation
import Testing
@testable import HavenCore
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

struct CodePairingTests {
    private static let code = "048213"

    private let contact = HavenContact(
        haven: HavenInfo(id: UUID(), name: "Mac of the test"),
        key: NoisePrivateKey().publicKey,
        addresses: [HavenAddress(kind: .homeNetwork, address: NetworkAddress("192.168.1.20")!), HavenAddress(kind: .vpn, address: NetworkAddress("100.64.0.10")!)],
        port: 42836
    )

    // Each message of one run, without the length before it.
    private struct Run {
        var client: CodePairingClient
        let opening: [UInt8]
        let offer: [UInt8]
        let answer: [UInt8]
        let server: CodePairingServer
    }

    private func body(_ message: [UInt8]) -> [UInt8] {
        Array(message.dropFirst(NoiseFrame.lengthBytes))
    }

    private func run(codeOfTheMac: String = code, codeOfHaven: String = code, channelOfTheMac: [UInt8] = CodePairing.channel(), channelOfHaven: [UInt8] = CodePairing.channel()) throws -> Run {
        var client = CodePairingClient(code: codeOfTheMac, channel: channelOfTheMac)
        let opening = body(try client.opening())
        let server = try CodePairingServer(opening: opening, code: codeOfHaven, channel: channelOfHaven)
        let offer = body(server.offer)
        let answer = body(try client.answer(offer: offer))
        return Run(client: client, opening: opening, offer: offer, answer: answer, server: server)
    }

    // What a program without the code of Haven can send as the last message: its own proof and
    // its own data, made with the code that it guessed.
    private func resultOfAFalseHaven(guessing guess: String, for client: inout CodePairingClient) throws -> [UInt8] {
        let opening = body(try client.opening())
        let nonce = CodePairing.randomBytes(CodePairing.nonceLength)
        let sessionID = Array(opening.dropFirst(2)) + nonce
        let side = try CodePairing.side(.initiator, code: guess, sessionID: sessionID, channel: CodePairing.channel())
        let answer = body(try client.answer(offer: nonce + side.share))
        let keys = try side.keys(otherShare: Array(answer.prefix(CPace.shareLength)), otherAssociatedData: CodePairing.macRole)
        return keys.proof + (try CodePairing.seal(Array(try JSONEncoder().encode(contact)), keys: keys, sessionID: sessionID))
    }

    @Test func aMacWithTheCodeGetsWhatAQRCodeGives() throws {
        let run = try run()

        let result = try run.server.result(answer: run.answer, contact: contact)
        let invitation = try run.client.invitation(result: body(result.bytes))

        #expect(run.opening.count == CodePairing.openingLength)
        #expect(run.offer.count == CodePairing.offerLength)
        #expect(run.answer.count == CodePairing.answerLength)
        #expect(body(result.bytes).count <= CodePairing.largestResultLength)
        #expect(CodePairingServer.isAskedFor(by: run.opening))
        #expect(invitation.haven == contact.haven)
        #expect(invitation.key == contact.key)
        #expect(invitation.addresses == contact.addresses)
        #expect(invitation.port == contact.port)
        #expect(invitation.codeBytes == result.pairingCode)
        #expect(result.pairingCode.count == SecureLink.codeLength)
    }

    @Test func thePairingCodeOfTheExchangeStartsThePairingOfANewDevice() throws {
        let run = try run()
        let result = try run.server.result(answer: run.answer, contact: contact)
        let invitation = try run.client.invitation(result: body(result.bytes))
        let haven = NoisePrivateKey()
        let mac = NoisePrivateKey()

        var device = try SecureLinkClient(key: mac, haven: haven.publicKey, code: try #require(invitation.codeBytes))
        let opening = body(try device.opening())

        #expect(throws: Never.self) {
            _ = try SecureLinkServer(opening: opening, kind: .pairing, key: haven, code: result.pairingCode)
        }
    }

    @Test func aMacWithAWrongCodeGetsNoAnswer() throws {
        let run = try run(codeOfTheMac: "048214")

        #expect(throws: CodePairingError.wrongCode) {
            _ = try run.server.result(answer: run.answer, contact: contact)
        }
    }

    @Test func aMacDoesNotAcceptAProgramThatAnswersInPlaceOfHaven() throws {
        var client = CodePairingClient(code: Self.code)
        let result = try resultOfAFalseHaven(guessing: "000000", for: &client)
        var clientOfAGoodGuess = CodePairingClient(code: Self.code)
        let resultOfAGoodGuess = try resultOfAFalseHaven(guessing: Self.code, for: &clientOfAGoodGuess)

        #expect(throws: CodePairingError.wrongCode) {
            _ = try client.invitation(result: result)
        }
        // The helper of this test is correct: with the code, its message is a message of Haven.
        #expect(try clientOfAGoodGuess.invitation(result: resultOfAGoodGuess).haven == contact.haven)
    }

    @Test func aRecordOfARunDoesNotWorkForANewRun() throws {
        let recorded = try run()
        let result = body(try recorded.server.result(answer: recorded.answer, contact: contact).bytes)
        var client = CodePairingClient(code: Self.code)
        _ = try client.opening()

        _ = try client.answer(offer: recorded.offer)

        #expect(throws: CodePairingError.wrongCode) {
            _ = try client.invitation(result: result)
        }
        #expect(throws: CodePairingError.wrongCode) {
            _ = try CodePairingServer(opening: body(try client.opening()), code: Self.code).result(answer: recorded.answer, contact: contact)
        }
    }

    // A person who only listens has each byte of a run. No byte is the code or the data of Haven.
    @Test func theBytesOfARunDoNotShowTheCodeOrTheDataOfHaven() throws {
        let run = try run()
        let result = body(try run.server.result(answer: run.answer, contact: contact).bytes)
        let record = run.opening + run.offer + run.answer + result
        let other = try self.run()

        func holds(_ part: [UInt8]) -> Bool {
            record.indices.contains { record[$0...].starts(with: part) }
        }

        #expect(!holds(Array(Self.code.utf8)))
        #expect(!holds(Array(contact.haven.name.utf8)))
        #expect(!holds(contact.key.bytes))
        #expect(!holds(Array(contact.key.text.utf8)))
        #expect(!holds(Array("192.168.1.20".utf8)))
        // Each run has new random parts, also with the same code.
        #expect(run.opening != other.opening)
        #expect(run.offer != other.offer)
        #expect(run.answer != other.answer)
    }

    @Test func aRecordedResultDoesNotOpenWithAGuessOfTheCode() throws {
        let run = try run()
        let result = body(try run.server.result(answer: run.answer, contact: contact).bytes)
        var listener = CodePairingClient(code: "048214")
        _ = try listener.opening()
        _ = try listener.answer(offer: run.offer)

        #expect(throws: CodePairingError.wrongCode) {
            _ = try listener.invitation(result: result)
        }
    }

    @Test func aChangeOfTheVersionOrTheKindOnTheWayMakesTheExchangeFail() throws {
        let otherVersion = try run(channelOfTheMac: CodePairing.channel(version: SecureLink.version + 1))
        let otherKind = try run(channelOfHaven: Array("Portal and Haven".utf8) + [SecureLink.version, SecureLink.Kind.pairing.rawValue])

        #expect(throws: CodePairingError.wrongCode) {
            _ = try otherVersion.server.result(answer: otherVersion.answer, contact: contact)
        }
        #expect(throws: CodePairingError.wrongCode) {
            _ = try otherKind.server.result(answer: otherKind.answer, contact: contact)
        }
    }

    @Test func onlyAFirstMessageOfThisVersionKindAndLengthAsksForTheExchange() throws {
        let opening = body(try CodePairingClient(code: Self.code).opening())
        var otherVersion = opening
        otherVersion[0] = SecureLink.version + 1
        var otherKind = opening
        otherKind[1] = SecureLink.Kind.pairing.rawValue

        #expect(CodePairingServer.isAskedFor(by: opening))
        #expect(!CodePairingServer.isAskedFor(by: otherVersion))
        #expect(!CodePairingServer.isAskedFor(by: otherKind))
        #expect(!CodePairingServer.isAskedFor(by: Array(opening.dropLast())))
        #expect(!CodePairingServer.isAskedFor(by: opening + [0]))
        #expect(!CodePairingServer.isAskedFor(by: []))
        #expect(throws: CodePairingError.notValid) {
            _ = try CodePairingServer(opening: otherKind, code: Self.code)
        }
    }

    // A Haven of before this exchange reads only the first message of a device or of a pairing.
    // It closes each other first message without an answer.
    @Test func aHavenOfBeforeTheExchangeDoesNotKnowItsFirstMessage() throws {
        let opening = body(try CodePairingClient(code: Self.code).opening())
        var device = try SecureLinkClient(key: NoisePrivateKey(), haven: NoisePrivateKey().publicKey)

        #expect(SecureLinkServer.kind(ofOpening: opening) == nil)
        #expect(!CodePairingServer.isAskedFor(by: body(try device.opening())))
    }

    @Test func aMessageOfAWrongLengthIsNotValid() throws {
        let run = try run()
        var client = CodePairingClient(code: Self.code)
        _ = try client.opening()

        #expect(throws: CodePairingError.notValid) {
            _ = try run.server.result(answer: Array(run.answer.dropLast()), contact: contact)
        }
        #expect(throws: CodePairingError.notValid) {
            _ = try client.answer(offer: Array(run.offer.dropLast()))
        }
        #expect(throws: CodePairingError.notValid) {
            _ = try run.client.invitation(result: [UInt8](repeating: 0, count: CPace.proofLength))
        }
        #expect(throws: CodePairingError.notValid) {
            _ = try CodePairingClient(code: Self.code).invitation(result: [UInt8](repeating: 0, count: 200))
        }
    }

    @Test func aResultThatSomebodyChangedIsRefused() throws {
        let run = try run()
        let result = body(try run.server.result(answer: run.answer, contact: contact).bytes)
        var otherProof = result
        otherProof[0] ^= 1
        var otherData = result
        otherData[CPace.proofLength] ^= 1

        #expect(throws: CodePairingError.wrongCode) {
            _ = try run.client.invitation(result: otherProof)
        }
        #expect(throws: CodePairingError.notValid) {
            _ = try run.client.invitation(result: otherData)
        }
    }

    @Test func aCodeHasSixNumbers() {
        let codes = (0..<2000).map { _ in CodePairing.newCode() }

        #expect(codes.allSatisfy(CodePairing.isCode))
        #expect(Set(codes).count > 1900)
        // One code in ten starts with a zero. The zero must stay.
        #expect(codes.contains { $0.hasPrefix("0") })
    }

    @Test func onlySixNumbersAreACode() {
        #expect(CodePairing.isCode("000000"))
        #expect(!CodePairing.isCode("12345"))
        #expect(!CodePairing.isCode("1234567"))
        #expect(!CodePairing.isCode("12a456"))
        #expect(!CodePairing.isCode("12 456"))
        #expect(!CodePairing.isCode("١٢٣٤٥٦"))
        #expect(!CodePairing.isCode(""))
        #expect(throws: CodePairingError.notValid) {
            var client = CodePairingClient(code: "12345")
            _ = try client.answer(offer: [UInt8](repeating: 1, count: CodePairing.offerLength))
        }
    }
}
