package enum OutboxResult: Equatable {
    case empty
    case blocked
    case failed
}

// The messages that wait for one client. A message is written whole or not at all, because the
// client cannot read half a message.
package struct Outbox {
    private var frames: [[UInt8]] = []
    private var first = 0
    private var offsetInFirst = 0

    // The number of bytes that ever came in and that ever went out. The difference waits.
    package private(set) var appendedBytes = 0
    package private(set) var writtenBytes = 0

    package init() {}

    package var byteCount: Int { appendedBytes - writtenBytes }

    package var isEmpty: Bool { byteCount == 0 }

    package mutating func append(_ frame: [UInt8]) {
        guard !frame.isEmpty else {
            return
        }
        frames.append(frame)
        appendedBytes += frame.count
    }

    package mutating func write(to descriptor: Int32) -> OutboxResult {
        while first < frames.count {
            let result = frames[first].withUnsafeBytes { buffer in
                Descriptor.write(descriptor, UnsafeRawBufferPointer(rebasing: buffer[offsetInFirst...]))
            }
            switch result {
            case .wrote(let count):
                advance(by: count)
            case .wouldBlock:
                return .blocked
            case .failed:
                return .failed
            }
        }
        return .empty
    }

    // Drops what waits, except a message of which a part is already on its way.
    package mutating func keepOnlyStartedFrame() {
        guard first < frames.count, offsetInFirst > 0 else {
            frames.removeAll()
            first = 0
            offsetInFirst = 0
            appendedBytes = writtenBytes
            return
        }
        let started = frames[first]
        frames = [started]
        first = 0
        appendedBytes = writtenBytes + started.count - offsetInFirst
    }

    private mutating func advance(by count: Int) {
        offsetInFirst += count
        writtenBytes += count
        guard offsetInFirst == frames[first].count else {
            return
        }

        frames[first] = []
        first += 1
        offsetInFirst = 0
        if first == frames.count {
            frames.removeAll(keepingCapacity: true)
            first = 0
        } else if first >= 256 {
            frames.removeFirst(first)
            first = 0
        }
    }
}
