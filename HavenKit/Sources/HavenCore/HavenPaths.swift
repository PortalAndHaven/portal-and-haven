import Foundation

package struct HavenPaths: Sendable, Equatable {
    package let home: URL
    // The folder of the state of the daemon. Without a folder of its own, it is inside the home.
    // So a test with its own home also has its own state.
    package let support: URL

    package init(home: URL, support: URL? = nil) {
        self.home = home
        self.support = support ?? home.appending(path: "support", directoryHint: .isDirectory)
    }

    // An iPhone or an iPad has no Haven of its own. So it has no standard folders.
    #if os(macOS)
    package static func standard(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        variant: HavenVariant = .current
    ) -> HavenPaths {
        if let override = HavenVariable.ofATest(HavenVariable.home, in: environment) {
            return HavenPaths(home: URL(filePath: override, directoryHint: .isDirectory))
        }

        let user = FileManager.default.homeDirectoryForCurrentUser
        return HavenPaths(
            home: user.appending(path: variant.homeFolderName, directoryHint: .isDirectory),
            support: user.appending(path: "Library/Application Support/\(variant.supportFolderName)", directoryHint: .isDirectory)
        )
    }
    #endif

    package var run: URL { home.appending(path: "run", directoryHint: .isDirectory) }

    package var logs: URL { home.appending(path: "log", directoryHint: .isDirectory) }

    // The files that Portal sends, with a folder for each session. A program in a session gets
    // the path of such a file. The folder is not in the temporary folder of the user, because
    // macOS empties that folder at a restart of the Mac.
    package var files: URL { home.appending(path: "files", directoryHint: .isDirectory) }

    // A folder for each AI tool whose switch is on in the Haven app, with the extension for that tool.
    package var extensions: URL { support.appending(path: "Adapters", directoryHint: .isDirectory) }

    // The socket of the daemon for each client: Portal, the Haven app and the haven tool.
    package var daemonSocket: URL { home.appending(path: "havend.sock", directoryHint: .notDirectory) }

    // The socket of Portal for the Mac, for the haven tool.
    package var portalSocket: URL { home.appending(path: "portal.sock", directoryHint: .notDirectory) }

    package func socket(for id: SessionID) -> URL {
        run.appending(path: "\(id.rawValue).sock", directoryHint: .notDirectory)
    }

    package func log(for id: SessionID) -> URL {
        logs.appending(path: "\(id.rawValue).log", directoryHint: .notDirectory)
    }

    package func sessionID(ofSocket url: URL) -> SessionID? {
        guard url.pathExtension == "sock" else {
            return nil
        }
        return SessionID(url.deletingPathExtension().lastPathComponent)
    }

    // Each session leaves one small log file. Without this, the folder grows forever.
    package func removeLogs(olderThan age: TimeInterval, now: Date = .now) {
        let files = (try? FileManager.default.contentsOfDirectory(at: logs, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.pathExtension == "log" {
            guard let id = SessionID(file.deletingPathExtension().lastPathComponent) else {
                continue
            }
            guard !FileManager.default.fileExists(atPath: socket(for: id).path(percentEncoded: false)) else {
                continue
            }
            let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let changed, now.timeIntervalSince(changed) > age {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    // Only the user may open these folders, because a socket in them gives a terminal.
    package func prepare() throws {
        for folder in [home, run, logs] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path(percentEncoded: false))
        }
    }
}
