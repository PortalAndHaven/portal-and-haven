import Foundation
import Synchronization
import Testing
@testable import HavenClient

struct ReportQueueTests {
    private final class Taken: Sendable {
        private let numbers = Mutex<[Int]>([])

        func add(_ number: Int) {
            numbers.withLock { $0.append(number) }
        }

        var all: [Int] {
            numbers.withLock { $0 }
        }
    }

    // A reader that needs some time for each report, as a model that changes its screens.
    private func slowReader(of queue: ReportQueue<Int>, into taken: Taken) -> Task<Void, Never> {
        Task {
            for await report in queue.reports {
                try? await Task.sleep(for: .milliseconds(40))
                taken.add(report)
            }
        }
    }

    @Test func theReaderGetsTheReportsInTheOrderOfTheConnection() async {
        let queue = ReportQueue<Int>()
        let taken = Taken()
        let reader = slowReader(of: queue, into: taken)

        for number in 1...5 {
            queue.give(number)
        }
        queue.finish()
        await reader.value

        #expect(taken.all == [1, 2, 3, 4, 5])
    }

    // The answer of a request comes on a different path than the reports. A request that
    // returns to its caller must not pass a report that the connection gave before the answer.
    @Test func theReaderHasEachEarlierReportWhenTheWaitEnds() async {
        let queue = ReportQueue<Int>()
        let taken = Taken()
        let reader = slowReader(of: queue, into: taken)

        queue.give(1)
        queue.give(2)
        queue.give(3)
        await queue.theReaderHasEachReport()
        let atTheEndOfTheWait = taken.all
        queue.finish()
        await reader.value

        #expect(atTheEndOfTheWait == [1, 2, 3])
    }

    @Test func aReportAfterTheWaitDoesNotHoldTheWait() async {
        let queue = ReportQueue<Int>()
        let taken = Taken()
        let reader = slowReader(of: queue, into: taken)

        queue.give(1)
        await queue.theReaderHasEachReport()
        let atTheEndOfTheWait = taken.all
        queue.give(2)
        queue.finish()
        await reader.value

        #expect(atTheEndOfTheWait == [1])
        #expect(taken.all == [1, 2])
    }

    // No reader takes a report after the end. A wait must not stay open for ever.
    @Test func aWaitAfterTheEndOfTheQueueEndsAtOnce() async {
        let queue = ReportQueue<Int>()
        queue.finish()

        await queue.theReaderHasEachReport()
    }

    // No reader is there, and none comes.
    @Test func aWaitThatIsOpenAtTheEndOfTheQueueEnds() async {
        let queue = ReportQueue<Int>()
        queue.give(1)
        let wait = Task {
            await queue.theReaderHasEachReport()
        }
        try? await Task.sleep(for: .milliseconds(20))

        queue.finish()
        await wait.value
    }

    // The reader of a model leaves its loop when the model is gone. The reports and the marks
    // that the queue still has then get no reader.
    @Test func aWaitEndsWhenTheReaderLeavesItsLoop() async {
        let queue = ReportQueue<Int>()
        let reader = Task {
            for await _ in queue.reports {
                try? await Task.sleep(for: .milliseconds(40))
                return
            }
        }

        queue.give(1)
        queue.give(2)
        await queue.theReaderHasEachReport()
        await reader.value
        await queue.theReaderHasEachReport()
    }
}
