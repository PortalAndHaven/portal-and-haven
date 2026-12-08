import Testing
@testable import HavenNoise

func bytes(_ hex: String) -> [UInt8] {
    var result: [UInt8] = []
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        result.append(UInt8(hex[index..<next], radix: 16)!)
        index = next
    }
    return result
}

struct NoiseHandshakeTests {
    private static let prologue: [UInt8] = [1, 2, 3]
    private static let code = [UInt8](repeating: 7, count: NoiseHandshake.presharedKeyLength)

    private func sides(
        _ pattern: NoiseHandshake.Pattern,
        device: NoisePrivateKey = NoisePrivateKey(),
        haven: NoisePrivateKey = NoisePrivateKey(),
        havenKeyOfTheDevice: NoisePublicKey? = nil,
        codeOfTheDevice: [UInt8]? = nil
    ) throws -> (device: NoiseHandshake, haven: NoiseHandshake) {
        let code = pattern == .ikPsk1 ? Self.code : []
        return (
            try .initiator(pattern, prologue: Self.prologue, localStatic: device, remoteStatic: havenKeyOfTheDevice ?? haven.publicKey, presharedKey: codeOfTheDevice ?? code),
            try .responder(pattern, prologue: Self.prologue, localStatic: haven, presharedKey: code)
        )
    }

    private func connected(_ pattern: NoiseHandshake.Pattern) throws -> (device: NoiseTransport, haven: NoiseTransport) {
        var (device, haven) = try sides(pattern)
        _ = try haven.readMessage(try device.writeMessage())
        _ = try device.readMessage(try haven.writeMessage())
        return (try device.transport(), try haven.transport())
    }

    private func next(in reader: inout NoiseFrameReader) throws -> [UInt8] {
        let message = reader.next()
        return try #require(message)
    }

    @Test(arguments: [NoiseHandshake.Pattern.ik, .ikPsk1])
    func theHandshakeGivesThePublicTestValues(_ pattern: NoiseHandshake.Pattern) throws {
        let vector = pattern == .ik ? NoiseVector.ik : NoiseVector.ikPsk1
        let responderStatic = try #require(NoisePrivateKey(bytes: bytes(vector.responderStatic)))
        var initiator = try NoiseHandshake.initiator(
            pattern,
            prologue: bytes(vector.prologue),
            localStatic: try #require(NoisePrivateKey(bytes: bytes(vector.initiatorStatic))),
            remoteStatic: responderStatic.publicKey,
            presharedKey: bytes(vector.presharedKey),
            ephemeral: try #require(NoisePrivateKey(bytes: bytes(vector.initiatorEphemeral)))
        )
        var responder = try NoiseHandshake.responder(
            pattern,
            prologue: bytes(vector.prologue),
            localStatic: responderStatic,
            presharedKey: bytes(vector.presharedKey),
            ephemeral: try #require(NoisePrivateKey(bytes: bytes(vector.responderEphemeral)))
        )
        #expect(pattern.name == vector.name)

        let first = try initiator.writeMessage(payload: bytes(vector.messages[0].payload))
        let firstPayload = try responder.readMessage(first)
        let second = try responder.writeMessage(payload: bytes(vector.messages[1].payload))
        let secondPayload = try initiator.readMessage(second)

        #expect(first == bytes(vector.messages[0].ciphertext))
        #expect(firstPayload == bytes(vector.messages[0].payload))
        #expect(second == bytes(vector.messages[1].ciphertext))
        #expect(secondPayload == bytes(vector.messages[1].payload))

        var initiatorSide = try initiator.transport()
        var responderSide = try responder.transport()
        #expect(initiatorSide.handshakeHash == bytes(vector.handshakeHash))
        #expect(responderSide.handshakeHash == bytes(vector.handshakeHash))

        for (index, message) in vector.messages.enumerated().dropFirst(2) {
            let fromInitiator = index % 2 == 0
            let sealed = fromInitiator
                ? try initiatorSide.seal(bytes(message.payload))
                : try responderSide.seal(bytes(message.payload))
            let opened = fromInitiator
                ? try responderSide.open(bytes(message.ciphertext))
                : try initiatorSide.open(bytes(message.ciphertext))

            #expect(sealed == (try NoiseFrame.frame(bytes(message.ciphertext))))
            #expect(opened == bytes(message.payload))
        }
    }

    @Test func theSideThatAnswersLearnsTheKeyOfTheStarter() throws {
        let deviceKey = NoisePrivateKey()
        var (device, haven) = try sides(.ik, device: deviceKey)
        #expect(haven.remoteStatic == nil)

        _ = try haven.readMessage(try device.writeMessage())

        #expect(haven.remoteStatic == deviceKey.publicKey)
        #expect(!haven.isDone)
    }

    @Test func aStarterWithADifferentKeyOfHavenIsRefused() throws {
        var (device, haven) = try sides(.ik, havenKeyOfTheDevice: NoisePrivateKey().publicKey)
        let first = try device.writeMessage()

        #expect(throws: NoiseError.decryptionFailed) {
            _ = try haven.readMessage(first)
        }
    }

    @Test func aStarterWithAWrongCodeIsRefusedAtTheFirstMessage() throws {
        var (device, haven) = try sides(.ikPsk1, codeOfTheDevice: [UInt8](repeating: 8, count: NoiseHandshake.presharedKeyLength))
        let first = try device.writeMessage()

        #expect(throws: NoiseError.decryptionFailed) {
            _ = try haven.readMessage(first)
        }
    }

    @Test func aStarterWithoutACodeIsRefusedWhenHavenExpectsACode() throws {
        let havenKey = NoisePrivateKey()
        var device = try NoiseHandshake.initiator(.ik, prologue: Self.prologue, localStatic: NoisePrivateKey(), remoteStatic: havenKey.publicKey)
        var haven = try NoiseHandshake.responder(.ikPsk1, prologue: Self.prologue, localStatic: havenKey, presharedKey: Self.code)
        let first = try device.writeMessage()

        #expect(throws: NoiseError.decryptionFailed) {
            _ = try haven.readMessage(first)
        }
    }

    @Test func aDifferentPrologueIsRefused() throws {
        let havenKey = NoisePrivateKey()
        var device = try NoiseHandshake.initiator(.ik, prologue: [1], localStatic: NoisePrivateKey(), remoteStatic: havenKey.publicKey)
        var haven = try NoiseHandshake.responder(.ik, prologue: [2], localStatic: havenKey)
        let first = try device.writeMessage()

        #expect(throws: NoiseError.decryptionFailed) {
            _ = try haven.readMessage(first)
        }
    }

    @Test func anAnswerOfADifferentHavenIsRefused() throws {
        var (device, _) = try sides(.ik)
        var (otherDevice, otherHaven) = try sides(.ik)
        _ = try device.writeMessage()
        _ = try otherHaven.readMessage(try otherDevice.writeMessage())
        let answer = try otherHaven.writeMessage()

        #expect(throws: NoiseError.decryptionFailed) {
            _ = try device.readMessage(answer)
        }
    }

    @Test func aFirstMessageThatIsTooShortIsRefused() throws {
        var (device, haven) = try sides(.ik)
        let first = try device.writeMessage()

        #expect(throws: NoiseError.messageTooShort) {
            _ = try haven.readMessage(Array(first.prefix(40)))
        }
    }

    @Test func aPublicKeyOfOnlyZerosIsRefused() throws {
        var (_, haven) = try sides(.ik)

        #expect(throws: NoiseError.invalidKey) {
            _ = try haven.readMessage([UInt8](repeating: 0, count: 96))
        }
    }

    @Test func aSideCannotWriteOrReadOutOfTurn() throws {
        var (device, haven) = try sides(.ik)

        #expect(throws: NoiseError.wrongTurn) {
            _ = try haven.writeMessage()
        }
        #expect(throws: NoiseError.wrongTurn) {
            _ = try device.readMessage([])
        }
        #expect(throws: NoiseError.handshakeNotDone) {
            _ = try device.transport()
        }
    }

    @Test func aCodeMustBe32Bytes() {
        #expect(throws: NoiseError.invalidPresharedKey) {
            _ = try NoiseHandshake.responder(.ikPsk1, prologue: [], localStatic: NoisePrivateKey(), presharedKey: [1, 2, 3])
        }
        #expect(throws: NoiseError.invalidPresharedKey) {
            _ = try NoiseHandshake.responder(.ik, prologue: [], localStatic: NoisePrivateKey(), presharedKey: Self.code)
        }
    }

    @Test(arguments: [NoiseHandshake.Pattern.ik, .ikPsk1])
    func theTwoSidesReadTheMessagesOfEachOther(_ pattern: NoiseHandshake.Pattern) throws {
        var (device, haven) = try connected(pattern)
        var reader = NoiseFrameReader()

        reader.append(try device.seal([1, 2, 3]))
        reader.append(try device.seal([4]))
        let first = try haven.open(try next(in: &reader))
        let second = try haven.open(try next(in: &reader))
        reader.append(try haven.seal([5, 6]))
        let answer = try device.open(try next(in: &reader))

        #expect(first == [1, 2, 3])
        #expect(second == [4])
        #expect(answer == [5, 6])
        #expect(reader.next() == nil)
    }

    @Test func aChangedMessageIsRefusedAndTheNextMessageStillOpens() throws {
        var (device, haven) = try connected(.ik)
        var message = Array(try device.seal([1, 2, 3]).dropFirst(NoiseFrame.lengthBytes))
        let good = message
        message[0] ^= 1

        #expect(throws: NoiseError.decryptionFailed) {
            _ = try haven.open(message)
        }
        #expect(try haven.open(good) == [1, 2, 3])
    }

    @Test func aMessageThatIsSentAgainIsRefused() throws {
        var (device, haven) = try connected(.ik)
        let message = Array(try device.seal([1, 2, 3]).dropFirst(NoiseFrame.lengthBytes))
        _ = try haven.open(message)

        #expect(throws: NoiseError.decryptionFailed) {
            _ = try haven.open(message)
        }
    }

    @Test func aMessageInADifferentOrderIsRefused() throws {
        var (device, haven) = try connected(.ik)
        _ = try device.seal([1])
        let second = Array(try device.seal([2]).dropFirst(NoiseFrame.lengthBytes))

        #expect(throws: NoiseError.decryptionFailed) {
            _ = try haven.open(second)
        }
    }

    @Test func aSideCannotReadItsOwnMessage() throws {
        var (device, _) = try connected(.ik)
        let message = Array(try device.seal([1]).dropFirst(NoiseFrame.lengthBytes))

        #expect(throws: NoiseError.decryptionFailed) {
            _ = try device.open(message)
        }
    }

    @Test func aLargeContentGoesInMoreThanOneMessage() throws {
        var (device, haven) = try connected(.ik)
        let content = (0..<(2 * NoiseTransport.largestPiece + 10)).map { UInt8(truncatingIfNeeded: $0) }
        var reader = NoiseFrameReader()
        let sealed = try device.seal(content)

        var received: [UInt8] = []
        var messages = 0
        for start in stride(from: 0, to: sealed.count, by: 1000) {
            reader.append(Array(sealed[start..<min(start + 1000, sealed.count)]))
            while let message = reader.next() {
                #expect(message.count <= NoiseFrame.maximumLength)
                received += try haven.open(message)
                messages += 1
            }
        }

        #expect(received == content)
        #expect(messages == 3)
    }

    @Test func emptyContentGivesNoMessage() throws {
        var (device, _) = try connected(.ik)

        #expect(try device.seal([]) == [])
    }
}

struct NoiseKeyTests {
    @Test func aPublicKeyBecomesTextAndBack() throws {
        let key = NoisePrivateKey().publicKey

        #expect(NoisePublicKey(text: key.text) == key)
        #expect(key.bytes.count == NoisePublicKey.length)
    }

    @Test func aPublicKeyOfADifferentLengthIsNotValid() {
        #expect(NoisePublicKey([1, 2, 3]) == nil)
        #expect(NoisePublicKey(text: "AQID") == nil)
        #expect(NoisePublicKey(text: "not base64") == nil)
    }

    @Test func aPrivateKeyComesBackFromItsBytes() throws {
        let key = NoisePrivateKey()

        let again = try #require(NoisePrivateKey(bytes: key.bytes))

        #expect(again.publicKey == key.publicKey)
        #expect(NoisePrivateKey(bytes: [1, 2, 3]) == nil)
    }

    @Test func twoNewKeysAreDifferent() {
        #expect(NoisePrivateKey().publicKey != NoisePrivateKey().publicKey)
    }
}
