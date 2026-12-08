import Foundation

// On a socket, each message of the handshake and each encrypted message has its length before it.
// The length is 2 bytes with the highest byte first. The specification advises this form.
package enum NoiseFrame {
    package static let lengthBytes = 2
    package static let maximumLength = 65535

    package static func frame(_ message: [UInt8]) throws -> [UInt8] {
        guard message.count <= maximumLength else {
            throw NoiseError.messageTooLarge(message.count)
        }
        return [UInt8(message.count >> 8), UInt8(message.count & 0xFF)] + message
    }
}

// Collects the bytes of a socket and gives back each complete message, without its length.
package struct NoiseFrameReader: Sendable {
    private var buffer: [UInt8] = []
    private var consumed = 0

    package init() {}

    package mutating func append(_ bytes: UnsafeRawBufferPointer) {
        buffer.append(contentsOf: bytes)
    }

    package mutating func append(_ bytes: [UInt8]) {
        buffer.append(contentsOf: bytes)
    }

    // The length of the message that arrives now. Nil when its two length bytes did not arrive yet.
    package var nextLength: Int? {
        guard buffer.count - consumed >= NoiseFrame.lengthBytes else {
            return nil
        }
        return Int(buffer[consumed]) << 8 | Int(buffer[consumed + 1])
    }

    package mutating func next() -> [UInt8]? {
        let available = buffer.count - consumed
        guard available >= NoiseFrame.lengthBytes else {
            compact()
            return nil
        }

        let length = Int(buffer[consumed]) << 8 | Int(buffer[consumed + 1])
        guard available >= NoiseFrame.lengthBytes + length else {
            compact()
            return nil
        }

        let start = consumed + NoiseFrame.lengthBytes
        consumed = start + length
        return Array(buffer[start..<consumed])
    }

    private mutating func compact() {
        guard consumed > 0 else {
            return
        }
        buffer.removeFirst(consumed)
        consumed = 0
    }
}

// The two keys of a connection after the handshake: one for each direction.
package struct NoiseTransport: Sendable {
    // The most bytes that fit in one encrypted message.
    package static let largestPiece = NoiseFrame.maximumLength - CipherState.tagLength

    private var sending: CipherState
    private var receiving: CipherState
    package let handshakeHash: [UInt8]

    init(sending: CipherState, receiving: CipherState, handshakeHash: [UInt8]) {
        self.sending = sending
        self.receiving = receiving
        self.handshakeHash = handshakeHash
    }

    // The bytes for the socket: one encrypted message or more, each with its length before it. The
    // other side must get them in this order and must get each one.
    package mutating func seal(_ plaintext: [UInt8]) throws -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(plaintext.count + (plaintext.count / Self.largestPiece + 1) * (NoiseFrame.lengthBytes + CipherState.tagLength))

        var start = 0
        while start < plaintext.count {
            let end = min(start + Self.largestPiece, plaintext.count)
            result += try NoiseFrame.frame(try sending.encrypt(Array(plaintext[start..<end])))
            start = end
        }
        return result
    }

    // The content of one encrypted message of the other side, without its length. A message that
    // somebody changed, sent again or sent in a different order gives an error.
    package mutating func open(_ message: [UInt8]) throws -> [UInt8] {
        try receiving.decrypt(message)
    }
}
