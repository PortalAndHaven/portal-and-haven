import Darwin
import Foundation
import HavenCore

// Opens the Haven app in the background. Sparkle can install an update when the user quits Haven. The new
// havend then starts with the launchd job of the older version, and macOS does not give it the name of its
// service. Only the Haven app can register the new job.
//
// This happens a few times for each version of havend, because macOS can refuse it for a moment. A user who
// quits Haven again keeps it closed after that.
enum HavenAppStart {
    static let mostTries = 3
    private static let fileName = "opened-haven-for"
    private static let variableOfLaunchd = "XPC_SERVICE_NAME"

    static func isOfTheLaunchdJob(_ environment: [String: String]) -> Bool {
        environment[variableOfLaunchd] == HavenIdentifiers.daemon
    }

    static func open(paths: HavenPaths, environment: [String: String]) {
        guard isOfTheLaunchdJob(environment),
              let executable = Bundle.main.executableURL?.resolvingSymlinksInPath(),
              let app = app(ofHavend: executable),
              let version = version(of: executable),
              !runs(app) else {
            return
        }
        let file = paths.support.appending(path: fileName, directoryHint: .notDirectory)
        guard takesATry(version: version, file: file) else {
            return
        }

        // havend stops directly after this, so nobody waits for the end of `open`.
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/open")
        process.arguments = ["-g", "-j", app.path(percentEncoded: false)]
        try? ProcessStarts.withLock { try process.run() }
    }

    // Counts the try in the file first. Without the count, each new start of havend would open the app.
    static func takesATry(version: String, file: URL) -> Bool {
        let lines = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n") ?? []
        let tries = lines.first.map(String.init) == version ? lines.count : 0
        guard tries < mostTries else {
            return false
        }
        let text = Array(repeating: version, count: tries + 1).joined(separator: "\n")
        return (try? Data(text.utf8).write(to: file, options: .atomic)) != nil
    }

    // havend is in `Contents/Helpers` of the app.
    static func app(ofHavend executable: URL) -> URL? {
        let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
        let app = contents.deletingLastPathComponent()
        return contents.lastPathComponent == "Contents" && app.pathExtension == "app" ? app : nil
    }

    private static func version(of executable: URL) -> String? {
        var info = stat()
        guard stat(executable.path(percentEncoded: false), &info) == 0 else {
            return nil
        }
        return "\(info.st_ino) \(info.st_mtimespec.tv_sec)"
    }

    private static func runs(_ app: URL) -> Bool {
        let folder = app.appending(path: "Contents/MacOS", directoryHint: .isDirectory).path(percentEncoded: false)
        return ProcessTable.current().parents.keys.contains { process in
            var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
            let length = proc_pidpath(process, &buffer, UInt32(buffer.count))
            return length > 0 && String(decoding: buffer[..<Int(length)], as: UTF8.self).hasPrefix(folder)
        }
    }
}
