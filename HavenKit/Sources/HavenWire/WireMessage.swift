import Foundation

package enum WireMessage: Equatable, Sendable {
    // From a client.
    case hello(Hello)
    case input([UInt8])
    case reply([UInt8])
    case focus(Bool)
    case resize(TerminalSize)
    case detach
    case infoRequest
    case endProgram
    case detachClients
    // The text of a template, from the daemon. The keeper types it into the program one time,
    // when the program is ready to read it, and then the Enter key.
    case startText([UInt8])
    // The AI tool of the session reported its start. So the start text does not wait longer for
    // the tool.
    case programIsReady
    // The user pressed the clear key in a window. The keeper clears the output of the session
    // for each window, also for a window that opens later. Only for a keeper whose `welcome`
    // says that it clears the screen. A keeper of before this message does not know it and
    // would close its connection.
    case clearScreen
    // The haven tool asks for the text of the session. The answer is `session text`. This message
    // and `typing` are only for a keeper whose `welcome` says that it knows them.
    case textRequest(TextRequest)
    // The haven tool types in the session. The answer is `typed`, when the program read it all.
    case typing(Typing)

    // From the keeper.
    case welcome(Welcome)
    case output([UInt8])
    case programExit(ProgramExit)
    case info(SessionInfo)
    case detached
    case refused(String)
    // Only to a window whose `hello` says that it follows the size. A client of before this
    // message does not know it and would close its connection.
    case sessionSize(SessionSizeNote)
    case sessionText(SessionText)
    case typed
}

package enum WireError: Error, Equatable, CustomStringConvertible {
    case unknownType(UInt8)
    case payloadTooLarge(Int)
    case badPayload(UInt8)

    package var description: String {
        switch self {
        case .unknownType(let type): "The message type \(type) is not known."
        case .payloadTooLarge(let size): "A message of \(size) bytes is larger than the limit."
        case .badPayload(let type): "The content of a message of type \(type) is not valid."
        }
    }
}

enum WireType: UInt8 {
    case hello = 1
    case input = 2
    case reply = 3
    case focus = 4
    case resize = 5
    case detach = 6
    case infoRequest = 7
    case endProgram = 8
    case detachClients = 9
    case startText = 10
    case programIsReady = 11
    case clearScreen = 12
    case textRequest = 13
    case typing = 14

    case welcome = 64
    case output = 65
    case programExit = 66
    case info = 67
    case detached = 68
    case refused = 69
    case sessionSize = 70
    case sessionText = 71
    case typed = 72
}

package enum WireFrame {
    // One byte for the type and four bytes for the length of the content.
    package static let headerLength = 5
    package static let maximumPayload = 16 * 1024 * 1024

    package static func encode(_ message: WireMessage) -> [UInt8] {
        switch message {
        case .hello(let hello): frame(.hello, json(hello))
        case .input(let bytes): frame(.input, bytes)
        case .reply(let bytes): frame(.reply, bytes)
        case .focus(let focused): frame(.focus, [focused ? 1 : 0])
        case .resize(let size): frame(.resize, json(size))
        case .detach: frame(.detach, [])
        case .infoRequest: frame(.infoRequest, [])
        case .endProgram: frame(.endProgram, [])
        case .detachClients: frame(.detachClients, [])
        case .startText(let bytes): frame(.startText, bytes)
        case .programIsReady: frame(.programIsReady, [])
        case .clearScreen: frame(.clearScreen, [])
        case .textRequest(let request): frame(.textRequest, json(request))
        case .typing(let typing): frame(.typing, json(typing))
        case .welcome(let welcome): frame(.welcome, json(welcome))
        case .output(let bytes): frame(.output, bytes)
        case .programExit(let exit): frame(.programExit, json(exit))
        case .info(let info): frame(.info, json(info))
        case .detached: frame(.detached, [])
        case .refused(let reason): frame(.refused, Array(reason.utf8))
        case .sessionSize(let note): frame(.sessionSize, json(note))
        case .sessionText(let text): frame(.sessionText, json(text))
        case .typed: frame(.typed, [])
        }
    }

    package static func encodeOutput(_ bytes: UnsafeRawBufferPointer) -> [UInt8] {
        var result = header(.output, length: bytes.count)
        result.append(contentsOf: bytes)
        return result
    }

    // The output messages for a large piece of output, such as the redraw of a long scrollback.
    // One message has a maximum size, so the piece goes in more than one message.
    package static func encodeOutput(_ bytes: [UInt8], piece: Int = largestOutputPiece) -> [[UInt8]] {
        stride(from: 0, to: bytes.count, by: piece).map { start in
            let end = min(start + piece, bytes.count)
            return bytes[start..<end].withUnsafeBytes { encodeOutput($0) }
        }
    }

    package static let largestOutputPiece = 256 * 1024

    static func decode(type: UInt8, payload: [UInt8]) throws -> WireMessage {
        guard let known = WireType(rawValue: type) else {
            throw WireError.unknownType(type)
        }

        switch known {
        case .hello: return .hello(try value(type, payload))
        case .input: return .input(payload)
        case .reply: return .reply(payload)
        case .focus:
            guard payload.count == 1 else {
                throw WireError.badPayload(type)
            }
            return .focus(payload[0] != 0)
        case .resize: return .resize(try value(type, payload))
        case .detach: return .detach
        case .infoRequest: return .infoRequest
        case .endProgram: return .endProgram
        case .detachClients: return .detachClients
        case .startText: return .startText(payload)
        case .programIsReady: return .programIsReady
        case .clearScreen: return .clearScreen
        case .textRequest: return .textRequest(try value(type, payload))
        case .typing: return .typing(try value(type, payload))
        case .welcome: return .welcome(try value(type, payload))
        case .output: return .output(payload)
        case .programExit: return .programExit(try value(type, payload))
        case .info: return .info(try value(type, payload))
        case .detached: return .detached
        case .refused: return .refused(String(decoding: payload, as: UTF8.self))
        case .sessionSize: return .sessionSize(try value(type, payload))
        case .sessionText: return .sessionText(try value(type, payload))
        case .typed: return .typed
        }
    }

    private static func frame(_ type: WireType, _ payload: [UInt8]) -> [UInt8] {
        frame(type: type.rawValue, payload)
    }

    static func frame(type: UInt8, _ payload: [UInt8]) -> [UInt8] {
        var result = header(type: type, length: payload.count)
        result.append(contentsOf: payload)
        return result
    }

    private static func header(_ type: WireType, length: Int) -> [UInt8] {
        header(type: type.rawValue, length: length)
    }

    private static func header(type: UInt8, length: Int) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(headerLength + length)
        result.append(type)
        withUnsafeBytes(of: UInt32(length).littleEndian) { result.append(contentsOf: $0) }
        return result
    }

    static func json<Value: Encodable>(_ value: Value) -> [UInt8] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = .sortedKeys
        return Array((try? encoder.encode(value)) ?? Data())
    }

    static func value<Value: Decodable>(_ type: UInt8, _ payload: [UInt8]) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        do {
            return try decoder.decode(Value.self, from: Data(payload))
        } catch {
            throw WireError.badPayload(type)
        }
    }
}

// Collects the bytes of a socket and gives back each complete message of one kind.
package protocol MessageDecoder {
    associatedtype Message

    mutating func append(_ bytes: UnsafeRawBufferPointer)
    mutating func next() throws -> Message?
}

package struct WireDecoder: MessageDecoder {
    private var frames = FrameReader()

    package init() {}

    package mutating func append(_ bytes: UnsafeRawBufferPointer) {
        frames.append(bytes)
    }

    package mutating func append(_ bytes: [UInt8]) {
        frames.append(bytes)
    }

    package mutating func next() throws -> WireMessage? {
        guard let frame = try frames.next() else {
            return nil
        }
        return try WireFrame.decode(type: frame.type, payload: frame.payload)
    }
}

// Collects the bytes of a socket and gives back each complete frame, without a look at its type.
// The keeper and the daemon use the same frame for their messages.
package struct FrameReader {
    private var buffer: [UInt8] = []
    private var consumed = 0
    // A side that needs only small messages can set less. The reader then refuses a larger one at its
    // header, before the content arrives.
    package var maximumPayload = WireFrame.maximumPayload

    package init() {}

    package mutating func append(_ bytes: UnsafeRawBufferPointer) {
        buffer.append(contentsOf: bytes)
    }

    package mutating func append(_ bytes: [UInt8]) {
        buffer.append(contentsOf: bytes)
    }

    package mutating func next() throws -> (type: UInt8, payload: [UInt8])? {
        let available = buffer.count - consumed
        guard available >= WireFrame.headerLength else {
            compact()
            return nil
        }

        let type = buffer[consumed]
        let length = Int(
            UInt32(buffer[consumed + 1])
                | UInt32(buffer[consumed + 2]) << 8
                | UInt32(buffer[consumed + 3]) << 16
                | UInt32(buffer[consumed + 4]) << 24
        )
        guard length <= maximumPayload else {
            throw WireError.payloadTooLarge(length)
        }
        guard available >= WireFrame.headerLength + length else {
            compact()
            return nil
        }

        let start = consumed + WireFrame.headerLength
        let payload = Array(buffer[start..<start + length])
        consumed = start + length
        return (type, payload)
    }

    // The bytes after the last complete frame. The daemon passes them on to a keeper when a client
    // sent them after `open session`.
    package mutating func takeRest() -> [UInt8] {
        let rest = Array(buffer[consumed...])
        buffer.removeAll()
        consumed = 0
        return rest
    }

    private mutating func compact() {
        guard consumed > 0 else {
            return
        }
        buffer.removeFirst(consumed)
        consumed = 0
    }
}
