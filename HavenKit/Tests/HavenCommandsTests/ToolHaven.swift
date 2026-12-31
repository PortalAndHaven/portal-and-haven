import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenMCP
@testable import HavenWire

// A Haven of its own for a test: the daemon program, a folder for a project, and the haven tool. Each
// test must call `cleanUp`, so no session and no daemon stays.
final class ToolHaven {
    struct Result {
        let output: String
        let errors: String
        let code: Int32
    }

    let paths = TestHome.make()
    private(set) var daemon: Process?

    init(startsTheDaemon: Bool = true) throws {
        try paths.prepare()
        for folder in [userHome, shop] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        if startsTheDaemon {
            try startDaemon()
        }
    }

    var userHome: String { paths.home.appending(path: "user").path(percentEncoded: false) }
    var shop: String { paths.home.appending(path: "shop").path(percentEncoded: false) }

    var environment: [String: String] {
        [
            HavenVariable.home: paths.home.path(percentEncoded: false),
            HavenVariable.keeper: TestProducts.keeper,
            "HOME": userHome,
            "PATH": "/usr/bin:/bin",
            "SHELL": "/bin/sh",
            "PS1": "$ ",
        ]
    }

    // The home folder of a session is that of the test, so its shell reads no file of the real user.
    func startDaemon() throws {
        let daemon = Process()
        daemon.executableURL = URL(filePath: TestProducts.daemon)
        daemon.environment = environment.merging([HavenVariable.listen: "127.0.0.1:0", HavenVariable.adapters: adapters.path(percentEncoded: false)]) { $1 }
        daemon.standardOutput = FileHandle.nullDevice
        daemon.standardError = FileHandle.nullDevice
        try daemon.run()
        self.daemon = daemon
        let answers = wait {
            guard let probe = try? UnixSocket.connect(to: paths.daemonSocket) else {
                return false
            }
            Descriptor.close(probe)
            return true
        }
        try #require(answers)
    }

    func stopDaemon() {
        daemon?.terminate()
        daemon?.waitForItsEnd()
        daemon = nil
    }

    // With a job, the program is a part of a conversation of Claude Code in the background.
    func environment(inside session: String?, job: String?) -> [String: String] {
        environment
            .merging(session.map { [HavenVariable.session: $0] } ?? [:]) { $1 }
            .merging(job.map { [HavenVariable.jobOfClaudeCode: "/Users/someone/.claude/jobs/\($0)"] } ?? [:]) { $1 }
    }

    // Runs the haven tool without a terminal.
    @discardableResult
    func run(_ arguments: String..., inside session: String? = nil, job: String? = nil, folder: String = "/tmp") throws -> Result {
        let process = Process()
        process.executableURL = URL(filePath: TestProducts.haven)
        process.arguments = arguments
        process.environment = environment(inside: session, job: job)
        process.currentDirectoryURL = URL(filePath: folder, directoryHint: .isDirectory)
        let (output, errors) = (Pipe(), Pipe())
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(output: String(decoding: outputData, as: UTF8.self), errors: String(decoding: errorData, as: UTF8.self), code: process.terminationStatus)
    }

    // As the user does it in the settings of the Haven app. The haven tool cannot give more access.
    func chooseInTheApp(_ access: MCPAccess) throws {
        let app = try DaemonConnection.open(socket: paths.daemonSocket, hello: LinkHello(client: .havenApp, name: "Haven app"))
        try app.send(.changeSettings(ChangeSettings(request: 1, settings: SentSettings(mcpAccess: access))))
        _ = try app.waitFor(timeout: 5000) { message -> Bool? in
            guard case .done(let done) = message else {
                return nil
            }
            return done.request == 1
        }
    }

    private var adapters: URL { paths.home.appending(path: "adapters", directoryHint: .isDirectory) }

    // An adapter for a program of a test, with its switch on or off. Call it before the start of the
    // daemon.
    func addAdapter(_ id: String, name: String, program: String, isOn: Bool) throws {
        let folder = adapters.appending(path: id, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let definition = ["id": id, "name": name, "program": program, "check": "true", "install": "true", "remove": "true", "prompt": "\(program) -- {prompt}"]
        try JSONEncoder().encode(definition).write(to: folder.appending(path: "adapter.json", directoryHint: .notDirectory))
        if isOn {
            try FileManager.default.createDirectory(at: paths.extensions.appending(path: id), withIntermediateDirectories: true)
        }
    }

    // A program with the name of Claude Code, for the sessions of this Haven.
    func makeClaude(_ script: String) throws {
        try makeTool("claude", script)
    }

    func makeTool(_ name: String, _ script: String) throws {
        let tools = paths.home.appending(path: "tools", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        let tool = tools.appending(path: name, directoryHint: .notDirectory)
        try Data(script.utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path(percentEncoded: false))
        try Data("PATH=\(tools.path(percentEncoded: false)):$PATH\n".utf8).write(to: URL(filePath: "\(userHome)/.profile"))
    }

    func json(_ result: Result) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(result.output.utf8))
    }

    // Adds the project Shop and gives the id of a new terminal in it.
    func startTerminal(_ name: String, command: String? = nil) throws -> String {
        try addShop()
        let result = try command.map { try run("start", "--detached", "--json", "--project", "Shop", "--name", name, "--", $0) }
            ?? run("start", "--detached", "--json", "--project", "Shop", "--name", name)
        return try #require(try json(result)["id"]?.text, "\(result.errors)")
    }

    func addShop() throws {
        if try !run("projects").output.contains("Shop ") {
            #expect(try run("project", "add", shop, "--name", "Shop").code == 0)
        }
    }

    // Reads the session until its text has this.
    func waitForText(_ text: String, in session: String) throws -> Bool {
        try wait { try run("read", session).output.contains(text) }
    }

    func wait(seconds: Double = 15, until condition: () throws -> Bool) rethrows -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        while try !condition() {
            guard Date.now < deadline else {
                return false
            }
            usleep(30_000)
        }
        return true
    }

    func cleanUp() {
        stopDaemon()
        for session in SessionDirectory(paths: paths).sessions() {
            let control = try? KeeperConnection.open(socket: paths.socket(for: session.id), hello: Hello(kind: .control))
            try? control?.send(.endProgram)
        }
        _ = wait { SessionDirectory(paths: paths).sessions().isEmpty }
        try? FileManager.default.removeItem(at: paths.home)
    }
}

// The MCP server of the haven tool, as an AI tool starts it.
final class ToolServer {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var rest = Data()
    private var lastID = 0

    init(_ haven: ToolHaven, inside session: String? = nil, job: String? = nil, folder: String = "/tmp") throws {
        process.executableURL = URL(filePath: TestProducts.haven)
        process.arguments = ["mcp"]
        process.environment = haven.environment(inside: session, job: job)
        process.currentDirectoryURL = URL(filePath: folder, directoryHint: .isDirectory)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    func ask(_ method: String, _ params: JSONValue = [:]) throws -> JSONValue {
        lastID += 1
        let message: JSONValue = ["jsonrpc": "2.0", "id": .int(lastID), "method": .string(method), "params": params]
        try input.fileHandleForWriting.write(contentsOf: JSONEncoder.mcp.encode(message) + [0x0A])

        while true {
            if let end = rest.firstIndex(of: 0x0A) {
                let line = Data(rest[..<end])
                rest = Data(rest[rest.index(after: end)...])
                let answer = try JSONDecoder().decode(JSONValue.self, from: line)
                #expect(answer["id"]?.int == lastID)
                return try #require(answer["result"], "\(answer)")
            }
            let more = output.fileHandleForReading.availableData
            try #require(!more.isEmpty, "The server closed its output.")
            rest += more
        }
    }

    func call(_ tool: String, _ arguments: JSONValue = [:]) throws -> JSONValue {
        try ask("tools/call", ["name": .string(tool), "arguments": arguments])
    }

    // The value of a call that must work.
    func value(_ tool: String, _ arguments: JSONValue = [:]) throws -> JSONValue {
        let result = try call(tool, arguments)
        #expect(result["isError"] == false, "\(result)")
        return try #require(result["structuredContent"])
    }

    // The sentence of a call that must not work.
    func error(_ tool: String, _ arguments: JSONValue = [:]) throws -> String? {
        let result = try call(tool, arguments)
        #expect(result["isError"] == true, "\(result)")
        return result["content"]?.array?.first?["text"]?.text
    }

    func tools() throws -> [String] {
        try ask("tools/list")["tools"]?.array?.compactMap { $0["name"]?.text } ?? []
    }

    // The server ends when its input ends.
    func close() -> Int32 {
        try? input.fileHandleForWriting.close()
        process.waitForItsEnd()
        return process.terminationStatus
    }
}

private extension Process {
    // `waitUntilExit` hears of the end only on the thread that started the process. An `async` test
    // can go on with a different thread, and that wait then never ends.
    func waitForItsEnd() {
        let deadline = Date.now.addingTimeInterval(15)
        while isRunning {
            if Date.now > deadline {
                kill(processIdentifier, SIGKILL)
            }
            usleep(10_000)
        }
    }
}
