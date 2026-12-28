import Darwin
import Synchronization

// One value that a different thread gives.
package final class Slot<Value: Sendable>: Sendable {
    private let stored = Mutex<Value?>(nil)

    package init() {}

    package var value: Value? { stored.withLock { $0 } }

    package func put(_ value: Value?) {
        stored.withLock { $0 = value }
    }
}

// Hands items from a different thread to an event loop. The loop waits for `descriptor` with poll.
package final class Inbox<Item: Sendable>: Sendable {
    package let descriptor: Int32
    private let writeEnd: Int32
    private let items = Mutex<[Item]>([])

    package init() throws {
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else {
            throw SystemError("pipe")
        }
        descriptor = ends[0]
        writeEnd = ends[1]
        for end in ends {
            try Descriptor.setCloseOnExec(end)
            try Descriptor.setNonBlocking(end)
        }
    }

    deinit {
        Descriptor.close(descriptor)
        Descriptor.close(writeEnd)
    }

    package func put(_ item: Item) {
        items.withLock { $0.append(item) }
        // A full pipe already wakes the loop.
        var byte: UInt8 = 1
        _ = Darwin.write(writeEnd, &byte, 1)
    }

    package func take() -> [Item] {
        var buffer = [UInt8](repeating: 0, count: 64)
        while case .bytes = Descriptor.read(descriptor, into: &buffer) {}
        return items.withLock { waiting in
            defer { waiting = [] }
            return waiting
        }
    }
}
