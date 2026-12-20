import Foundation

// The reports of a connection for one reader, in the order in which the connection gave them.
//
// The connection gives its reports on its own queue, and the reader takes them on its own thread.
// The answer of a request comes back on a different path. So an answer can reach the reader
// before a report that the connection gave earlier, and the reader would then still have the
// state of before its own request. A request waits with `theReaderHasEachReport` until that
// cannot be so.
public final class ReportQueue<Report: Sendable>: Sendable {
    fileprivate enum Entry: Sendable {
        case report(Report)
        // The number of a wait.
        case mark(Int)
    }

    private let entries: AsyncStream<Entry>
    private let giver: AsyncStream<Entry>.Continuation
    private let waits = ReportQueueWaits()

    public init() {
        (entries, giver) = AsyncStream.makeStream(of: Entry.self)
    }

    public func give(_ report: Report) {
        giver.yield(.report(report))
    }

    // The reader gets what the queue has and then no more. Each open wait ends now.
    public func finish() {
        giver.finish()
        waits.endEach()
    }

    // For the one reader: `for await report in queue.reports`.
    public var reports: Reports {
        Reports(entries: entries, waits: waits)
    }

    // Returns when the reader took each report that the queue got before this call, and asked
    // for the next one. Returns at once after `finish` and after the reader stopped.
    public func theReaderHasEachReport() async {
        await withCheckedContinuation { waiter in
            guard let number = waits.add(waiter) else {
                waiter.resume()
                return
            }
            if case .terminated = giver.yield(.mark(number)) {
                waits.end(number)
            }
        }
    }

    public struct Reports: AsyncSequence {
        fileprivate let entries: AsyncStream<Entry>
        fileprivate let waits: ReportQueueWaits

        public func makeAsyncIterator() -> Iterator {
            Iterator(entries: entries.makeAsyncIterator(), reader: ReportQueueReader(waits: waits))
        }

        public struct Iterator: AsyncIteratorProtocol {
            fileprivate var entries: AsyncStream<Entry>.Iterator
            fileprivate let reader: ReportQueueReader

            // The reader asks for the next report only after its work for the one before. So a
            // mark at this place says that the reader has each earlier report.
            public mutating func next(isolation actor: isolated (any Actor)? = #isolation) async -> Report? {
                while let entry = await entries.next(isolation: actor) {
                    switch entry {
                    case .report(let report):
                        return report
                    case .mark(let number):
                        reader.waits.end(number)
                    }
                }
                return nil
            }
        }
    }
}

// The waits that are open. A wait must also end when no reader takes its mark anymore. Without
// that, the request that waits would never return.
private final class ReportQueueWaits: @unchecked Sendable {
    private let lock = NSLock()
    private var open: [Int: CheckedContinuation<Void, Never>] = [:]
    private var lastNumber = 0
    private var isOver = false

    // Nil when no reader comes anymore.
    func add(_ waiter: CheckedContinuation<Void, Never>) -> Int? {
        lock.withLock {
            guard !isOver else {
                return nil
            }
            lastNumber += 1
            open[lastNumber] = waiter
            return lastNumber
        }
    }

    func end(_ number: Int) {
        lock.withLock { open.removeValue(forKey: number) }?.resume()
    }

    func endEach() {
        let waiters = lock.withLock {
            isOver = true
            let waiters = Array(open.values)
            open = [:]
            return waiters
        }
        for waiter in waiters {
            waiter.resume()
        }
    }
}

// Lives as long as the loop of the reader. A reader that leaves its loop takes no mark anymore.
private final class ReportQueueReader: Sendable {
    let waits: ReportQueueWaits

    init(waits: ReportQueueWaits) {
        self.waits = waits
    }

    deinit {
        waits.endEach()
    }
}
