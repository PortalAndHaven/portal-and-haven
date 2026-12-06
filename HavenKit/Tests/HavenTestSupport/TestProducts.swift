import Foundation
import HavenCore

package enum TestProducts {
    // The folder with the programs that this build made. The test bundle is in the same folder.
    package static var folder: URL {
        if let bundle = Bundle.allBundles.first(where: { $0.bundlePath.hasSuffix(".xctest") }) {
            return bundle.bundleURL.deletingLastPathComponent()
        }
        return URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: ".build/debug", directoryHint: .isDirectory)
    }

    package static var keeper: String { folder.appending(path: "haven-keeper").path(percentEncoded: false) }

    package static var haven: String { folder.appending(path: "haven").path(percentEncoded: false) }

    package static var daemon: String { folder.appending(path: "havend").path(percentEncoded: false) }
}

package enum TestHome {
    // The home is in /tmp, because the folder for temporary files of macOS has a path that is too
    // long for a socket.
    package static func make() -> HavenPaths {
        HavenPaths(home: URL(filePath: "/tmp/hv-\(SessionID.random().rawValue)", directoryHint: .isDirectory))
    }
}
