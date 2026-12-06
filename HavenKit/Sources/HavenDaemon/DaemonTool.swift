import Darwin
import Foundation
import HavenCore

// The start of havend, the daemon of Haven. One loop on one thread follows the keepers. The
// sockets for the clients come next.
public enum DaemonTool {
    private static let refreshTime = Duration.seconds(1)
    private static let cleanTime = Duration.seconds(24 * 3600)

    public static func main() {
        do {
            try run(environment: ProcessInfo.processInfo.environment)
        } catch {
            report(error)
            exit(1)
        }
    }

    // Runs until SIGTERM. The stop changes nothing: each keeper continues, and the next start of
    // the daemon finds it again.
    static func run(environment: [String: String]) throws {
        let signals = try Signals.pipe()
        try Signals.watch(SIGTERM)
        // The daemon starts each keeper and never waits for its end. With this, macOS keeps no
        // ended keeper in the process list.
        Signals.ignore(SIGCHLD)

        let paths = HavenPaths.standard(environment: environment)
        try paths.prepare()

        let store = try HavenStore(
            folder: paths.support,
            havenName: Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
            homeFolder: FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        )
        let engine = try HavenEngine(
            store: store,
            paths: paths,
            environment: environment,
            terminfoFolder: SessionEnvironment.terminfoFolder(forExecutable: Bundle.main.executableURL)
        )

        let clock = ContinuousClock()
        var nextRefresh = clock.now + refreshTime
        var nextClean = clock.now

        while true {
            if clock.now >= nextClean {
                attempt { try engine.removeOldEndedSessions() }
                nextClean = clock.now + cleanTime
            }
            if clock.now >= nextRefresh {
                attempt { try engine.refresh() }
                attempt { try engine.save() }
                nextRefresh = clock.now + refreshTime
            }

            var entries = [pollfd(fd: signals, events: Int16(POLLIN), revents: 0)]
            entries += engine.descriptors.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            let ready = poll(&entries, nfds_t(entries.count), milliseconds(until: nextRefresh, on: clock))
            // The stop has no risk for a session. So after an error of poll, the daemon stops and
            // macOS starts it again.
            if ready < 0, errno != EINTR {
                throw SystemError("poll")
            }
            guard ready > 0 else {
                continue
            }

            if entries[0].revents != 0, Signals.received(on: signals).contains(SIGTERM) {
                attempt { try engine.save() }
                return
            }
            for entry in entries.dropFirst() where entry.revents != 0 {
                attempt { try engine.readable(entry.fd) }
            }
        }
    }

    private static func milliseconds(until moment: ContinuousClock.Instant, on clock: ContinuousClock) -> Int32 {
        let wait = moment - clock.now
        let milliseconds = wait.components.seconds * 1000 + wait.components.attoseconds / 1_000_000_000_000_000
        return Int32(clamping: max(0, milliseconds + 1))
    }

    // An error of one turn must not stop the daemon, because the next turn can work again.
    private static func attempt(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            report(error)
        }
    }

    private static func report(_ error: Error) {
        FileHandle.standardError.write(Data("havend: \(error)\n".utf8))
    }
}
