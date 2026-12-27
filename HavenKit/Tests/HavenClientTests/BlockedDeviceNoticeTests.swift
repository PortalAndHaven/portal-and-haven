import Foundation
import Testing
@testable import HavenClient
@testable import HavenLink

struct BlockedDeviceNoticeTests {
    private let first = BlockedDevice(name: "First")
    private let second = BlockedDevice(name: "Second")

    @Test func eachDeviceIsNewOneTime() {
        var notice = BlockedDeviceNotice()

        let new = [notice.add([first]), notice.add([first]), notice.add([first, second])]

        #expect(new == [[first], [], [second]])
        #expect(notice.open == [first, second])
    }

    // The list of havend starts empty after its new start, and it can have a new device at once.
    @Test func aDeviceOfANewStartOfHavendIsNewAfterTheUserClosedTheBox() {
        var notice = BlockedDeviceNotice()
        _ = notice.add([first])
        notice.close()

        let afterTheEmptyList = notice.add([])
        let new = notice.add([second])

        #expect(afterTheEmptyList.isEmpty)
        #expect(new == [second])
        #expect(notice.open == [second])
    }

    @Test func aNewStartOfTheAppRepeatsNothingAndKeepsTheOpenBox() throws {
        var notice = BlockedDeviceNotice()
        _ = notice.add([first])

        var stored = try JSONDecoder().decode(BlockedDeviceNotice.self, from: JSONEncoder().encode(notice))
        let new = stored.add([first])

        #expect(new.isEmpty)
        #expect(stored.open == [first])
    }
}
