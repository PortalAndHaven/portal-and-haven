import ArgumentParser
import Foundation
import HavenClient
import HavenCore
import HavenWire

enum Attaching {
    // Shows a session in this terminal until the user detaches or the program ends. With a route,
    // the session is of a Haven on a different Mac.
    static func attach(to id: SessionID, through route: HavenRoute? = nil, paths: HavenPaths, environment: [String: String]) throws {
        if let current = environment[HavenVariable.session] {
            throw CommandFailure("This terminal is inside the session \(current). Detach first with Ctrl+\\.")
        }

        let terminal = LocalTerminal()
        guard terminal.isTerminal else {
            throw CommandFailure("A session needs a terminal. Run this command in a terminal window.")
        }

        let session: AttachSession
        do {
            session = try route.map { try AttachSession(session: id, through: $0, terminal: terminal) } ?? AttachSession(socket: paths.socket(for: id), terminal: terminal)
        } catch let error as SystemError where error.code == ECONNREFUSED || error.code == ENOENT {
            throw CommandFailure("The session \(id.rawValue) does not run anymore.")
        }
        let label = session.session.label
        let outcome = try session.run()

        switch outcome {
        case .detached:
            terminal.write(TerminalReset.moveToLastRow(rows: terminal.size().rows))
            print("\n[haven: detached from \(label). The session continues.]")
        case .programEnded(let exit):
            print("\n[haven: the session \(label) ended.]")
            throw ExitCode(exit.shellCode)
        case .connectionLost:
            terminal.write(TerminalReset.fromAnyScreen)
            print("\n[haven: the connection to the session \(label) is lost.]")
            throw ExitCode.failure
        }
    }
}
