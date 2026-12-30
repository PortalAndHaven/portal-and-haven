import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

// The folders of one daemon for a test: a home for the keepers, the state folder inside it and a
// home folder for the user of the sessions. Each test must call `cleanUp`, so no keeper stays.
final class TestHaven {
    let paths = TestHome.make()
    let size = TerminalSize(columns: 80, rows: 24)

    init() throws {
        try paths.prepare()
        try FileManager.default.createDirectory(atPath: userHome, withIntermediateDirectories: true)
    }

    var userHome: String { paths.home.appending(path: "user").path(percentEncoded: false) }

    // What the daemon of the test has as its environment. A session gets a part of it.
    var environment: [String: String] {
        [
            "PATH": "/usr/bin:/bin",
            "SHELL": "/bin/sh",
            "HOME": userHome,
            HavenVariable.keeper: TestProducts.keeper,
        ]
    }

    func store() throws -> HavenStore {
        try HavenStore(folder: paths.support, havenName: "Test Mac", homeFolder: userHome)
    }

    // A device that is paired before the start of the daemon. Haven writes notes only for an iPhone or an iPad.
    @discardableResult
    func pairADevice(_ kind: DeviceKind = .iPhone) throws -> StoredDevice {
        let key = NoisePrivateKey().publicKey
        let device = try store().update { $0.addDevice(name: "Test device", kind: kind, publicKey: key, at: .now) }
        try HavenKeyStore.folder(paths.support).save(HavenKeys(devices: [key]))
        return device
    }

    func engine(_ store: HavenStore, now: Date = .now) throws -> HavenEngine {
        try HavenEngine(store: store, paths: paths, environment: environment, terminfoFolder: nil, now: now)
    }

    func folder(_ name: String) throws -> String {
        let path = paths.home.appending(path: name).path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    func file(_ name: String) -> String {
        paths.home.appending(path: name).path(percentEncoded: false)
    }

    func text(in file: String) -> String? {
        (try? String(contentsOfFile: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func number(in file: String) -> Int32? {
        text(in: file).flatMap { Int32($0) }
    }

    func makeProgram(_ path: String, script: String) throws {
        try Data(script.utf8).write(to: URL(filePath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    }

    // The path as the system call `getcwd` gives it to a program, without a link in it.
    func physicalPath(of folder: String) -> String? {
        guard let resolved = realpath(folder, nil) else {
            return nil
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    func hasSocket(_ id: SessionID) -> Bool {
        FileManager.default.fileExists(atPath: paths.socket(for: id).path(percentEncoded: false))
    }

    // What the state file has now. It shows that a change is stored and not only in memory.
    func storedState() -> HavenState? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: paths.support.appending(path: "state.json")) else {
            return nil
        }
        return try? decoder.decode(HavenState.self, from: data)
    }

    // Starts a keeper without the engine, as the haven tool does. `nextTo` is the session of its
    // option `--next-to`.
    func launchKeeper(command: [String] = ["/bin/sh"], name: String? = nil, in folder: String, nextTo: SessionID? = nil) throws -> SessionID {
        let id = SessionID.random()
        let request = LaunchRequest(id: id, name: name, command: command, workingDirectory: folder, size: size, environment: environment, nextTo: nextTo)
        try KeeperLauncher.launch(request, paths: paths)
        return id
    }

    // Starts the real daemon program on the folders of this test and waits until its socket for
    // the clients takes a connection. The socket file of a daemon that was killed can still be
    // there. So the file alone is not enough. A session of this daemon runs /bin/sh, not the shell
    // of the user.
    //
    // With `forDevices`, the daemon also listens for devices. It uses a free port on the Mac itself.
    // With `adapters`, the daemon reads the adapters of that folder.
    // With `withTheHomeOfTheTestUser`, a session of this daemon has the home folder of the test.
    // Its login shell then reads the start files of that folder, and not those of the real user.
    // With `power`, the daemon reads the state of the Mac from that file.
    func startDaemon(forDevices: Bool = false, adapters: String? = nil, withTheHomeOfTheTestUser: Bool = false, power: URL? = nil) throws -> Process {
        let daemon = Process()
        daemon.executableURL = URL(filePath: TestProducts.daemon)
        daemon.environment = [
            HavenVariable.home: paths.home.path(percentEncoded: false),
            HavenVariable.keeper: TestProducts.keeper,
            "PATH": "/usr/bin:/bin",
            "SHELL": "/bin/sh",
        ]
        .merging(forDevices ? [HavenVariable.listen: "127.0.0.1:0"] : [:]) { $1 }
        .merging(adapters.map { [HavenVariable.adapters: $0] } ?? [:]) { $1 }
        .merging(withTheHomeOfTheTestUser ? ["HOME": userHome] : [:]) { $1 }
        .merging(power.map { [HavenVariable.samplePower: $0.path(percentEncoded: false)] } ?? [:]) { $1 }
        daemon.standardOutput = FileHandle.nullDevice
        daemon.standardError = FileHandle.nullDevice
        try daemon.run()

        _ = try wait {
            guard let probe = try? UnixSocket.connect(to: paths.daemonSocket) else {
                return false
            }
            Descriptor.close(probe)
            return true
        }
        return daemon
    }

    func stop(_ daemon: Process) {
        guard daemon.isRunning else {
            return
        }
        daemon.terminate()
        if (try? wait { !daemon.isRunning }) != true {
            kill(daemon.processIdentifier, SIGKILL)
        }
    }

    func client(_ name: String = "test", app: ClientApp = .portal, followsTemplates: Bool = false, writesNotes: Bool = false, followsColorsAndFont: Bool = false, followsAwake: Bool = false, followsProjectOrder: Bool = false) throws -> TestClient {
        try TestClient(socket: paths.daemonSocket, name: name, app: app, followsTemplates: followsTemplates, writesNotes: writesNotes, followsColorsAndFont: followsColorsAndFont, followsAwake: followsAwake, followsProjectOrder: followsProjectOrder)
    }

    // Types in the session as a window does, and closes the window again. A keeper can drop what
    // a client sent just before its close. So the window asks for the data of the session, and
    // the answer shows that the keeper read the text. The two go in one write: the text can end the
    // session, and the keeper is then gone before a second write.
    func type(_ text: String, in id: SessionID) throws {
        let window = try KeeperConnection.open(socket: paths.socket(for: id), hello: Hello(kind: .terminal, size: size))
        try window.send([.input(Array(text.utf8)), .infoRequest])

        while true {
            if case .info = try window.nextMessage(timeout: 2000) {
                return
            }
        }
    }

    // Types one program that makes the file and then sleeps. So the file proves that a program
    // holds the terminal. With `touch file; sleep 30` the shell makes the file before it starts
    // sleep. A check between the two then finds no program.
    func typeSleep(markedBy file: String, in id: SessionID) throws {
        try type("sh -c 'touch \(file); sleep 30'\r", in: id)
    }

    // The shell of a new session runs its start files first. In that time it holds a program for
    // a moment. So a check directly after the start can find a program on a slow computer. This
    // waits until `holdsAProgram` gives false.
    func waitUntilTheShellIsIdle(_ holdsAProgram: () throws -> Bool) throws -> Bool {
        try wait { try !holdsAProgram() }
    }

    // Waits for the condition. With an engine, it does the work of the loop of the daemon in that
    // time: it gives the engine each message of a keeper.
    func wait(_ engine: HavenEngine? = nil, seconds: Double = 10, until condition: () throws -> Bool) throws -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        while try !condition() {
            guard Date.now < deadline else {
                return false
            }

            var entries = (engine?.descriptors ?? []).map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            guard poll(&entries, nfds_t(entries.count), 20) > 0 else {
                continue
            }
            for entry in entries where entry.revents != 0 {
                try engine?.readable(entry.fd)
            }
        }
        return true
    }

    func cleanUp() {
        for session in SessionDirectory(paths: paths).sessions() {
            let control = try? KeeperConnection.open(socket: paths.socket(for: session.id), hello: Hello(kind: .control))
            try? control?.send(.endProgram)
        }
        _ = try? wait { SessionDirectory(paths: paths).sessions().isEmpty }
        try? FileManager.default.removeItem(at: paths.home)
    }
}
