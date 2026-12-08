import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenWire

public enum HavenRequestError: Error, Equatable, LocalizedError {
    // Haven did the request and it did not work.
    case failed(String)
    // Haven did not get the request, or the connection closed before the answer.
    case offline

    public var errorDescription: String? {
        switch self {
        case .failed(let reason): reason
        case .offline: "Portal has no connection to Haven at the moment."
        }
    }
}

// The control connection of Portal or of the Haven app to Haven. It follows the projects and the
// sessions. It sends the requests of the user. When Haven stops, it connects again by itself.
//
// All work is on one queue. The callbacks come on that queue.
public final class HavenConnection: @unchecked Sendable {
    public enum Status: Equatable, Sendable {
        case connecting
        case connected(HavenInfo)
        // Haven does not run, or the connection closed.
        case offline(String)
        // Haven runs and does not accept this client, for example because the daemon that runs has
        // a different version of the messages.
        case refused(String)
    }

    public var onStatus: @Sendable (Status) -> Void = { _ in }
    public var onChange: @Sendable (HavenSnapshot) -> Void = { _ in }
    // What happens in the pairing that this client started with `startPairing`.
    public var onPairingChange: @Sendable (PairingChange) -> Void = { _ in }

    private typealias Answer = @Sendable (Result<LinkMessage, HavenRequestError>) -> Void

    private let route: HavenRoute
    private let hello: LinkHello
    private let retryDelay: TimeInterval
    // The wait after a try that Haven did not accept. Haven counts each such try of an address.
    // After too many of them in a minute, it accepts nothing from that address for a time. So a
    // device that the user removed must not try again each few seconds.
    private let notAcceptedDelay: TimeInterval
    private let queue = DispatchQueue(label: "haven.connection")
    private var connection: DaemonConnection?
    private var readSource: DispatchSourceRead?
    private var snapshot = HavenSnapshot()
    private var lastRequest = 0
    private var waiting: [Int: Answer] = [:]
    private var isStarted = false
    private var status: Status?

    public convenience init(socket: URL = DaemonConnection.standardSocket, client: ClientApp, name: String, retryDelay: TimeInterval = 2) {
        self.init(route: .local(socket), hello: LinkHello(client: client, name: name), retryDelay: retryDelay)
    }

    // The connection of Portal on a paired device, over the network.
    public convenience init(route: DeviceRoute, name: String, device: DeviceKind, retryDelay: TimeInterval = 2) {
        self.init(route: .device(route), hello: LinkHello(client: .portal, name: name, device: device), retryDelay: retryDelay)
    }

    init(route: HavenRoute, hello: LinkHello, retryDelay: TimeInterval, notAcceptedDelay: TimeInterval = 30) {
        self.route = route
        self.hello = hello
        self.retryDelay = retryDelay
        self.notAcceptedDelay = max(retryDelay, notAcceptedDelay)
    }

    public func start() {
        queue.async { [self] in
            guard !isStarted else {
                return
            }
            isStarted = true
            connect()
        }
    }

    public func stop() {
        queue.sync {
            isStarted = false
            status = nil
            disconnect()
        }
    }

    // Sends a request with a new number. The answer is the message of the daemon with that number.
    // A `failed` answer throws its reason.
    public func perform(_ request: @escaping @Sendable (Int) -> LinkMessage) async throws -> LinkMessage {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard let connection else {
                    continuation.resume(throwing: HavenRequestError.offline)
                    return
                }
                lastRequest += 1
                let number = lastRequest
                waiting[number] = { continuation.resume(with: $0) }
                do {
                    try connection.send(request(number))
                } catch {
                    waiting[number] = nil
                    continuation.resume(throwing: HavenRequestError.offline)
                }
            }
        }
    }

    // MARK: - The connection

    private func connect() {
        guard isStarted, connection == nil else {
            return
        }
        // A new try after a lost connection keeps the status offline until it works.
        if status == nil {
            report(.connecting)
        }

        do {
            let opened = try DaemonConnection.open(route: route, hello: hello)
            try opened.send(.watch)
            connection = opened

            let source = DispatchSource.makeReadSource(fileDescriptor: opened.descriptor, queue: queue)
            source.setEventHandler { [self] in
                do {
                    handle(try opened.receiveAvailable())
                } catch {
                    lose(.offline("Haven closed the connection."))
                }
            }
            source.resume()
            readSource = source

            report(.connected(opened.haven))
            handle([.welcome(opened.welcome)] + (try opened.takeBufferedMessages()))
        } catch let error as SystemError where error.code == ENOENT || error.code == ECONNREFUSED {
            lose(.offline("Haven does not run."))
        } catch ConnectionError.refused(let reason) {
            lose(.refused(reason))
        } catch DeviceRouteError.notReachable {
            lose(.offline(DeviceRouteError.notReachable.description))
        } catch let error as DeviceRouteError {
            lose(.refused(error.description), retryAfter: notAcceptedDelay)
        } catch {
            lose(.offline("\(error)"))
        }
    }

    private func lose(_ newStatus: Status, retryAfter delay: TimeInterval? = nil) {
        disconnect()
        guard isStarted else {
            return
        }
        report(newStatus)
        queue.asyncAfter(deadline: .now() + (delay ?? retryDelay)) { [self] in
            connect()
        }
    }

    private func report(_ newStatus: Status) {
        guard newStatus != status else {
            return
        }
        status = newStatus
        onStatus(newStatus)
    }

    private func disconnect() {
        readSource?.cancel()
        readSource = nil
        connection = nil

        let answers = waiting.values
        waiting.removeAll()
        for answer in answers {
            answer(.failure(.offline))
        }
    }

    private func handle(_ messages: [LinkMessage]) {
        var changed = false
        for message in messages {
            switch message {
            case .done(let done):
                waiting.removeValue(forKey: done.request)?(.success(message))
            case .memory(let memory):
                waiting.removeValue(forKey: memory.request)?(.success(message))
            case .appearance(let appearance):
                waiting.removeValue(forKey: appearance.request)?(.success(message))
            case .folders(let folders):
                waiting.removeValue(forKey: folders.request)?(.success(message))
            case .programChecked(let check):
                waiting.removeValue(forKey: check.request)?(.success(message))
            case .settings(let settings):
                waiting.removeValue(forKey: settings.request)?(.success(message))
            case .access(let access):
                waiting.removeValue(forKey: access.request)?(.success(message))
            case .pairing(let pairing):
                waiting.removeValue(forKey: pairing.request)?(.success(message))
            case .pairingChanged(let change):
                onPairingChange(change)
            case .failed(let failure):
                waiting.removeValue(forKey: failure.request)?(.failure(.failed(failure.reason)))
            default:
                changed = snapshot.apply(message) || changed
            }
        }
        if changed {
            onChange(snapshot)
        }
    }
}

// The requests of Portal, with the answer that each one gives.
extension HavenConnection {
    public func addProject(name: String, folder: String) async throws -> UUID? {
        try await done { .addProject(AddProject(request: $0, name: name, folder: folder)) }.project
    }

    public func renameProject(_ project: UUID, to name: String) async throws {
        _ = try await done { .renameProject(RenameProject(request: $0, project: project, name: name)) }
    }

    public func removeProject(_ project: UUID) async throws {
        _ = try await done { .removeProject(RemoveProject(request: $0, project: project)) }
    }

    public func startSession(in project: UUID, program: SessionProgram, size: TerminalSize) async throws -> SessionID? {
        try await done { .startSession(StartSession(request: $0, project: project, program: program, size: size)) }.session
    }

    public func endSession(_ session: SessionID) async throws {
        _ = try await done { .endSession(EndSession(request: $0, session: session)) }
    }

    public func renameSession(_ session: SessionID, to name: String) async throws {
        _ = try await done { .renameSession(RenameSession(request: $0, session: session, name: name)) }
    }

    public func allowNameChange(of session: SessionID, _ allowed: Bool) async throws {
        _ = try await done { .allowNameChange(AllowNameChange(request: $0, session: session, allowed: allowed)) }
    }

    public func closeSession(_ session: SessionID) async throws {
        _ = try await done { .closeSession(CloseSession(request: $0, session: session)) }
    }

    // Also true for a program in the background and for a program after Ctrl+Z, because the end of
    // the shell stops them.
    public func programRuns(in session: SessionID) async throws -> Bool {
        guard case .programChecked(let check) = try await perform({ .programCheck(ProgramCheck(request: $0, session: session)) }) else {
            throw HavenRequestError.failed("Haven gave a different answer.")
        }
        return check.programRuns
    }

    public func appearance() async throws -> [String] {
        guard case .appearance(let appearance) = try await perform({ .appearanceRequest(AppearanceRequest(request: $0)) }) else {
            throw HavenRequestError.failed("Haven gave a different answer.")
        }
        return appearance.lines
    }

    // The folders inside a folder on the Mac with Haven. Without a path, the home folder of the user.
    public func folders(in path: String? = nil) async throws -> LinkFolders {
        guard case .folders(let folders) = try await perform({ .folderRequest(FolderRequest(request: $0, path: path)) }) else {
            throw HavenRequestError.failed("Haven gave a different answer.")
        }
        return folders
    }

    public func memory() async throws -> [SessionMemory] {
        guard case .memory(let memory) = try await perform({ .memoryRequest(MemoryRequest(request: $0)) }) else {
            throw HavenRequestError.failed("Haven gave a different answer.")
        }
        return memory.sessions
    }

    public func renameHaven(to name: String) async throws {
        _ = try await done { .renameHaven(RenameHaven(request: $0, name: name)) }
    }

    public func settings() async throws -> HavenSettings {
        guard case .settings(let answer) = try await perform({ .settingsRequest(SettingsRequest(request: $0)) }) else {
            throw HavenRequestError.failed("Haven gave a different answer.")
        }
        return answer.settings
    }

    public func changeSettings(to settings: HavenSettings) async throws {
        _ = try await done { .changeSettings(ChangeSettings(request: $0, settings: settings)) }
    }

    // True when a session of this Haven can open each file on the Mac.
    public func canOpenAllFiles() async throws -> Bool {
        guard case .access(let access) = try await perform({ .accessRequest(AccessRequest(request: $0)) }) else {
            throw HavenRequestError.failed("Haven gave a different answer.")
        }
        return access.canOpenAllFiles
    }

    // MARK: Devices

    // Asks Haven for a new code for "Add a device". The code before it stops. Only a client on the
    // Mac with Haven can ask.
    public func startPairing() async throws -> LinkPairing {
        guard case .pairing(let pairing) = try await perform({ .startPairing(StartPairing(request: $0)) }) else {
            throw HavenRequestError.failed("Haven gave a different answer.")
        }
        return pairing
    }

    // The answer of the user for the device that waits. With `accepted`, it gives the id of the
    // new device.
    @discardableResult
    public func confirmPairing(_ accepted: Bool) async throws -> UUID? {
        try await done { .confirmPairing(ConfirmPairing(request: $0, accepted: accepted)) }.device
    }

    public func cancelPairing() async throws {
        _ = try await done { .cancelPairing(CancelPairing(request: $0)) }
    }

    public func removeDevice(_ device: UUID) async throws {
        _ = try await done { .removeDevice(RemoveDevice(request: $0, device: device)) }
    }

    // Lets Haven look at the network connections of the Mac now, for example after the user
    // turned on a VPN.
    public func checkNetworks() async throws {
        _ = try await done { .checkNetworks(CheckNetworks(request: $0)) }
    }

    private func done(_ request: @escaping @Sendable (Int) -> LinkMessage) async throws -> LinkDone {
        guard case .done(let done) = try await perform(request) else {
            throw HavenRequestError.failed("Haven gave a different answer.")
        }
        return done
    }
}
