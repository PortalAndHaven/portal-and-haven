import Foundation
import Testing

struct LaunchJobTests {
    // Without this key, each program in a session waits for the other programs when the Mac is
    // busy. The launchd job is in the folder LaunchServices of the repository.
    @Test func theSessionsGetThePriorityOfATerminalApp() throws {
        let file = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "LaunchServices/daemon.plist")

        let job = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])

        #expect(job["ProcessType"] as? String == "Interactive")
    }
}
