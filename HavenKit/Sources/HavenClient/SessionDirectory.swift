import Darwin
import Foundation
import HavenCore
import HavenWire

package enum SessionLookupError: Error, Equatable, CustomStringConvertible {
    case notFound(String)
    case manyWithName(String, [SessionID])

    package var description: String {
        switch self {
        case .notFound(let reference):
            "There is no session with the id or the name \(reference). Run `haven list` to see the sessions."
        case .manyWithName(let name, let ids):
            "More than one session has the name \(name). Use an id: \(ids.map(\.rawValue).joined(separator: ", "))."
        }
    }
}

// The sessions of this user. Each running keeper has one socket in the run folder.
package struct SessionDirectory {
    package let paths: HavenPaths

    package init(paths: HavenPaths) {
        self.paths = paths
    }

    package func sessions() -> [SessionInfo] {
        let sockets = (try? FileManager.default.contentsOfDirectory(at: paths.run, includingPropertiesForKeys: nil)) ?? []
        return sockets
            .filter { paths.sessionID(ofSocket: $0) != nil }
            .compactMap(information)
            .sorted { $0.startedAt < $1.startedAt }
    }

    package func find(_ reference: String) throws -> SessionInfo {
        let all = sessions()
        if let byID = all.first(where: { $0.id.rawValue == reference }) {
            return byID
        }

        let byName = all.filter { $0.name == reference }
        guard let match = byName.first else {
            throw SessionLookupError.notFound(reference)
        }
        guard byName.count == 1 else {
            throw SessionLookupError.manyWithName(reference, byName.map(\.id))
        }
        return match
    }

    // A socket file without a keeper stays behind when a keeper is killed. Nobody can use it, so it goes.
    private func information(ofSocket socket: URL) -> SessionInfo? {
        do {
            return try KeeperConnection.open(socket: socket, hello: Hello(kind: .control), timeout: 1000).session
        } catch let error as SystemError where error.code == ECONNREFUSED {
            unlink(socket.path(percentEncoded: false))
            return nil
        } catch {
            return nil
        }
    }
}
