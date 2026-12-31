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

    private func value(_ byte: UInt8) throws -> CheckNumberValue {
        try #require(CheckNumberValue(bytes: Array(repeating: byte, count: 32)))
    }

    // The two values below are from a separate calculation with Python.
    @Test func theNumberOfTwoValuesNeverChanges() throws {
        let number = CheckNumber(handshakeHash: Array(0..<32), ofPortal: try value(1), ofHaven: try value(2))

        #expect(number.rawValue == "38421220")
    }

    @Test func theCommitmentToAValueNeverChanges() throws {
        let commitment = try value(1).commitment(handshakeHash: Array(0..<32))

        #expect(commitment.map { String(format: "%02x", $0) }.joined() == "3f7b219b1531dedece3891da1cfbdcbee384ce653d94244df8acb4aed546eb31")
    }

    @Test func eachPartChangesTheNumber() throws {
        let hash = Array(UInt8(0)..<32)
        let otherHash = Array(UInt8(1)..<33)

        let numbers = Set([
            CheckNumber(handshakeHash: hash, ofPortal: try value(1), ofHaven: try value(2)),
            CheckNumber(handshakeHash: otherHash, ofPortal: try value(1), ofHaven: try value(2)),
            CheckNumber(handshakeHash: hash, ofPortal: try value(3), ofHaven: try value(2)),
            CheckNumber(handshakeHash: hash, ofPortal: try value(1), ofHaven: try value(3)),
            CheckNumber(handshakeHash: hash, ofPortal: try value(2), ofHaven: try value(1)),
        ])

        #expect(numbers.count == 5)
    }

    @Test func aCommitmentFitsOnlyItsValueAndItsConnection() throws {
        let hash = Array(UInt8(0)..<32)
        let commitment = try value(1).commitment(handshakeHash: hash)

        #expect(commitment != (try value(2).commitment(handshakeHash: hash)))
        #expect(commitment != (try value(1).commitment(handshakeHash: Array(UInt8(1)..<33))))
    }

    @Test func eachValueIsNew() {
        #expect(CheckNumberValue() != CheckNumberValue())
    }

    @Test(arguments: [0, 31, 33])
    func aValueOfADifferentLengthIsNotValid(_ length: Int) {
        let text = Data(repeating: 1, count: length).base64EncodedString()

        #expect(CheckNumberValue(bytes: Array(repeating: 1, count: length)) == nil)
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(CheckNumberValue.self, from: Data("{\"value\":\"\(text)\"}".utf8))
        }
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
