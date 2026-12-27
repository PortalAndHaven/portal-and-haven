import Darwin
import Foundation
import HavenAdapters
import HavenClient
import HavenCore

enum DaemonError: Error, Equatable, CustomStringConvertible {
    case alreadyRuns(String)

    var description: String {
        switch self {
        case .alreadyRuns(let socket): "A different havend runs already and answers on \(socket)."
        }
    }
}

// What havend does for the reports of its own crashes. The program gives these two steps. So the
// code of the daemon does not need the SDK of the crash reports, and a test starts none. Each
// call comes on the thread of the loop, which is the main thread of havend.
public struct DaemonCrashReports: Sendable {
    // The switch "Send crash reports" of the Haven app. The call comes at the start, and after
    // each change of the settings.
    public var apply: @Sendable (_ isOn: Bool) -> Void
    // The names that a report must not hold. The call comes at the start, and after each save.
    public var remember: @Sendable (_ names: Set<String>) -> Void

    public init(apply: @escaping @Sendable (_ isOn: Bool) -> Void, remember: @escaping @Sendable (_ names: Set<String>) -> Void) {
        self.apply = apply
        self.remember = remember
    }

    public static let none = DaemonCrashReports(apply: { _ in }, remember: { _ in })
}

// The start of havend, the daemon of Haven. One loop on one thread follows the keepers and serves
// the clients.
public enum DaemonTool {
    private static let refreshTime = Duration.seconds(1)
    private static let cleanTime = Duration.seconds(24 * 3600)
    private static let networkCheckTime = Duration.seconds(5)
    // With "Right away", the files of a session go in the second check after its end.
    private static let fileCheckTime = Duration.seconds(10)

    public static func main(crashReports: DaemonCrashReports = .none) {
        do {
            try run(environment: ProcessInfo.processInfo.environment, crashReports: crashReports)
        } catch {
            report(error)
            exit(1)
        }
    }

    // Runs until SIGTERM, or until an update replaced its file. The stop changes nothing: each keeper
    // continues, and the next start of the daemon finds it again.
    static func run(environment: [String: String], crashReports: DaemonCrashReports = .none) throws {
        var ownFile = OwnProgramFile()
        let signals = try Signals.pipe()
        try Signals.watch(SIGTERM)
        // The daemon starts each keeper and never waits for its end. With this, macOS keeps no
        // ended keeper in the process list.
        Signals.ignore(SIGCHLD)
        // A write to a client that already closed must give an error, not stop the daemon. Each
        // socket has a setting for this too. This covers a write to something that is no socket.
        Signals.ignore(SIGPIPE)

        let paths = HavenPaths.standard(environment: environment)
        try paths.prepare()

        // Only one daemon may own the state file and the socket. macOS starts one daemon. But a
        // person can start a second one by hand.
        if let other = try? UnixSocket.connect(to: paths.daemonSocket) {
            Descriptor.close(other)
            throw DaemonError.alreadyRuns(paths.daemonSocket.path(percentEncoded: false))
        }

        let store = try HavenStore(
            folder: paths.support,
            havenName: Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
            homeFolder: FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        )
        // The crash reports start here and not at the first line of the program. A report of the
        // run before goes a moment after their start, and the names for it are in the state.
        // A name stays in this list after its session or project is gone, until the end of havend.
        var privateNames = store.privateNames
        crashReports.remember(privateNames)
        crashReports.apply(store.state.settings.sendsCrashReports)

        let engine = try HavenEngine(
            store: store,
            paths: paths,
            environment: environment,
            terminfoFolder: SessionEnvironment.terminfoFolder(forExecutable: Bundle.main.executableURL),
            adapters: adaptersFolder(environment: environment, executable: Bundle.main.executableURL)
                .map { Adapter.all(in: $0).map(\.definition) } ?? []
        )
        // The socket for the clients opens after the engine found the keepers. So the first
        // client gets each session that runs.
        let check = ClientCheck.ofThisProgram()
        let access = DeviceAccess(
            keyStore: .standard(paths: paths, environment: environment, team: check.team),
            fixedAddress: DeviceAccess.FixedAddress(environment[HavenVariable.listen]),
            port: HavenVariant.current.devicePort,
            log: report
        )
        let server = try LinkServer(engine: engine, paths: paths, check: check, appearance: .standard(), access: access, log: report)
        defer { server.stop() }

        let awake = MacAwake(environment: environment)
        server.onSettingsChange = {
            awake.look(engine, server)
            crashReports.apply(engine.state.settings.sendsCrashReports)
        }

        let clock = ContinuousClock()
        var nextRefresh = clock.now + refreshTime
        var nextClean = clock.now
        var nextNetworkCheck = clock.now
        var nextFileCheck = clock.now

        while true {
            if clock.now >= nextClean {
                attempt { try engine.removeOldEndedSessions() }
                nextClean = clock.now + cleanTime
            }
            if clock.now >= nextNetworkCheck {
                if ownFile?.isReplaced() == true {
                    report("Haven was updated. This older havend stops, so macOS starts the new one.")
                    attempt { try engine.save() }
                    return
                }
                // An address of the Mac comes and goes, for example with a VPN.
                server.listenForDevices()
                nextNetworkCheck = clock.now + networkCheckTime
            }
            if clock.now >= nextFileCheck {
                server.removeOldFiles()
                nextFileCheck = clock.now + fileCheckTime
            }
            if clock.now >= awake.nextLook {
                awake.look(engine, server, now: clock.now)
            }
            if clock.now >= nextRefresh {
                attempt { try engine.refresh() }
                attempt { try engine.removeToolsThatAreGone() }
                attempt { try engine.save() }
                privateNames.formUnion(engine.state.privateNames)
                crashReports.remember(privateNames)
                nextRefresh = clock.now + refreshTime
            }

            // poll leaves out a descriptor of -1.
            var entries = [signals, awake.powerChanges ?? -1].map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            let keeperStart = entries.count
            entries += engine.descriptors.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            let serverStart = entries.count
            entries += server.pollEntries()

            let wake = min(nextRefresh, server.nextDeadline ?? nextRefresh)
            let ready = poll(&entries, nfds_t(entries.count), milliseconds(until: wake, on: clock))
            // The stop has no risk for a session. So after an error of poll, the daemon stops and
            // macOS starts it again.
            if ready < 0, errno != EINTR {
                throw SystemError("poll")
            }

            if ready > 0, entries[0].revents != 0, Signals.received(on: signals).contains(SIGTERM) {
                attempt { try engine.save() }
                return
            }
            if ready > 0, entries[1].revents != 0 {
                awake.powerChanged()
            }
            for entry in entries[keeperStart..<serverStart] where entry.revents != 0 {
                attempt { try engine.readable(entry.fd) }
            }
            // The server also has work when no socket is ready, such as a change that waited.
            server.handle(entries[serverStart...], now: clock.now)
        }
    }

    // The adapters are in the folder Resources of the Haven app, and the daemon is in its folder
    // Helpers. A daemon outside an app gets the folder from its environment.
    static func adaptersFolder(environment: [String: String], executable: URL?) -> URL? {
        if let folder = environment[HavenVariable.adapters], !folder.isEmpty {
            return URL(filePath: folder, directoryHint: .isDirectory)
        }
        return executable?
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "Resources/Adapters", directoryHint: .isDirectory)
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
        report("\(error)")
    }

    private static func report(_ line: String) {
        FileHandle.standardError.write(Data("havend: \(line)\n".utf8))
    }
}
