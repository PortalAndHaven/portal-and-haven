import Foundation
import HavenCore

// The program `haven-helper`. The user approves it one time in Login Items, and macOS then runs it
// as an administrator. macOS starts it for a request of havend, at the start of the Mac and after a
// crash. It ends by itself when nobody needs it.
public enum HelperTool {
    public static func main() -> Never {
        let helper = Helper(team: CodeTeam.ofThisProgram())
        helper.start()
        dispatchMain()
    }
}

// All work is on one queue. So the helper never ends in the middle of a request.
private final class Helper: NSObject, NSXPCListenerDelegate, LidService, @unchecked Sendable {
    // Only an administrator can write here. Haven and Haven Dev share it.
    private static let folder = URL(filePath: "/var/db/nl.roodfruit.haven.keeps-awake", directoryHint: .isDirectory)
    private static let timeBetweenChecks = DispatchTimeInterval.seconds(1)
    private static let idleTime = Duration.seconds(30)
    private static let mostTriesToStop = 3

    private let queue = DispatchQueue(label: "haven.helper")
    private let listener = NSXPCListener(machServiceName: HavenIdentifiers.helper)
    private let endSignal: DispatchSourceSignal
    private let clock = SuspendingClock()
    private let keeper: LidKeeper
    private let requirement: String?
    private let programAtTheStart = ProgramFile.current()
    private var lastRequest: SuspendingClock.Instant

    init(team: String?) {
        lastRequest = clock.now
        keeper = LidKeeper(mac: ThisMac(), folder: Self.folder, name: HavenIdentifiers.helper, now: lastRequest)
        requirement = team.map {
            "identifier \"\(HavenIdentifiers.daemon)\" and anchor apple generic and certificate leaf[subject.OU] = \"\($0)\""
        }
        signal(SIGTERM, SIG_IGN)
        endSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
        super.init()
    }

    func start() {
        // macOS stops the helper: the Mac shuts down, or the user turned Haven off in Login Items.
        endSignal.setEventHandler { [self] in
            end()
        }
        endSignal.resume()
        listener.delegate = self
        listener.resume()
        checkLater()
    }

    // Only havend with the signature of the same developer may ask. A build with no signature
    // accepts nobody, because nothing else can prove who asks.
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let requirement else {
            return false
        }
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: LidService.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func keepAwake(hasExternalDisplay: Bool, reply: @escaping @Sendable (Bool) -> Void) {
        perform(reply) { $0.keepAwake(for: $1, hasExternalDisplay: hasExternalDisplay, now: $2) }
    }

    func letGo(hasExternalDisplay: Bool, reply: @escaping @Sendable (Bool) -> Void) {
        perform(reply) { $0.letGo(for: $1, hasExternalDisplay: hasExternalDisplay, now: $2) }
    }

    private func perform(_ reply: @escaping @Sendable (Bool) -> Void, _ work: @escaping @Sendable (LidKeeper, uid_t, SuspendingClock.Instant) -> Bool) {
        // Only on the thread of the call, macOS tells who asks.
        guard let user = NSXPCConnection.current()?.effectiveUserIdentifier else {
            reply(false)
            return
        }
        queue.async { [self] in
            lastRequest = clock.now
            reply(work(keeper, user, clock.now))
        }
    }

    private func checkLater() {
        queue.asyncAfter(deadline: .now() + Self.timeBetweenChecks) { [self] in
            keeper.check(now: clock.now)
            if !keeper.isHolding, clock.now >= lastRequest + Self.idleTime {
                exit(0)
            }
            // The user updated Haven or removed it. After an update, the next request of havend
            // starts the new program, and that one holds the Mac again. After a removal, no request
            // comes, and nothing can turn the setting off later.
            if ProgramFile.current() != programAtTheStart {
                end()
            }
            checkLater()
        }
    }

    // An exit with an error makes macOS start the helper again. That run finds the file of this one.
    private func end() -> Never {
        for _ in 0..<Self.mostTriesToStop where keeper.stop(now: clock.now) {
            exit(0)
        }
        exit(1)
    }
}

private struct ProgramFile: Equatable {
    let number: UInt64
    let changedAt: Date?

    static func current() -> ProgramFile? {
        guard let path = Bundle.main.executableURL?.path(percentEncoded: false), let attributes = try? FileManager.default.attributesOfItem(atPath: path) else {
            return nil
        }
        return ProgramFile(number: (attributes[.systemFileNumber] as? UInt64) ?? 0, changedAt: attributes[.modificationDate] as? Date)
    }
}
