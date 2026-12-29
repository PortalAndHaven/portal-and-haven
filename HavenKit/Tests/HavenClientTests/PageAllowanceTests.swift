import Testing
@testable import HavenClient

struct PageAllowanceTests {
    private let start = ContinuousClock.now

    private func usedUp() -> PageAllowance {
        var allowance = PageAllowance(at: start)
        for _ in 0..<PageAllowance.mostFiles {
            _ = allowance.allowsOneMoreFile()
        }
        _ = allowance.allowsMoreBytes(PageAllowance.mostBytes)
        return allowance
    }

    @Test func aPageGetsNoMoreThanItsFilesAndItsBytes() {
        var allowance = PageAllowance(at: start)

        let files = (0..<PageAllowance.mostFiles + 5).filter { _ in allowance.allowsOneMoreFile() }
        let allBytes = allowance.allowsMoreBytes(PageAllowance.mostBytes)
        let oneMoreByte = allowance.allowsMoreBytes(1)

        #expect(files.count == PageAllowance.mostFiles)
        #expect(allBytes)
        #expect(!oneMoreByte)
    }

    @Test(arguments: [(59, false), (60, true)])
    func aPageThatLoadsItselfAgainGetsItsFilesAfterAMinute(second: Int, gets: Bool) {
        var allowance = usedUp()

        for earlier in 1...second {
            allowance.startAgainForAPage(at: start + .seconds(earlier))
        }
        let file = allowance.allowsOneMoreFile()
        let bytes = allowance.allowsMoreBytes(1)

        #expect(file == gets)
        #expect(bytes == gets)
    }

    @Test func aStatusPageKeepsItsImages() {
        var allowance = PageAllowance(at: start)
        var given = 0

        for load in 0..<500 {
            allowance.startAgainForAPage(at: start + .seconds(load * 10))
            given += (0..<20).filter { _ in allowance.allowsOneMoreFile() }.count
        }

        #expect(given == 500 * 20)
    }
}
