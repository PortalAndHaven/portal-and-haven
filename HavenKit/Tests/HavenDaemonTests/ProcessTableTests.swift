import Darwin
import Testing
@testable import HavenDaemon

struct ProcessTableTests {
    private let table = ProcessTable(parents: [0: 0, 1: 0, 10: 1, 11: 10, 12: 11, 13: 10, 20: 1])

    @Test func theFamilyOfAProcessHasEachProcessThatDescendsFromIt() {
        #expect(table.family(of: 10).sorted() == [10, 11, 12, 13])
        #expect(table.family(of: 12) == [12])
    }

    @Test func aProcessThatIsGoneHasNoFamily() {
        #expect(table.family(of: 99).isEmpty)
        #expect(table.family(of: 0).isEmpty)
        #expect(table.family(of: -1).isEmpty)
    }

    @Test func theCurrentTableHasThisProcessWithItsParent() {
        let current = ProcessTable.current()

        #expect(current.parents[getpid()] == getppid())
        #expect(current.family(of: getppid()).contains(getpid()))
    }

    @Test func theFootprintOfThisProcessIsLargerThanZero() {
        #expect(ProcessTable.footprint(of: getpid()) > 0)
    }

    @Test func aProcessThatIsGoneHasNoFootprint() {
        #expect(ProcessTable.footprint(of: -1) == 0)
    }
}
