import Darwin
import Foundation

package enum ExecutableFinder {
    // Finds a command the way a shell does: a name with a slash is a path, another name is looked
    // up in the folders of PATH.
    package static func find(_ command: String, environment: [String: String], workingDirectory: String) -> String? {
        if command.contains("/") {
            let path = command.hasPrefix("/") ? command : "\(workingDirectory)/\(command)"
            return isExecutableFile(path) ? path : nil
        }

        let folders = (environment["PATH"] ?? "/usr/bin:/bin").split(separator: ":", omittingEmptySubsequences: true)
        for folder in folders {
            let path = "\(folder)/\(command)"
            if isExecutableFile(path) {
                return path
            }
        }
        return nil
    }

    private static func isExecutableFile(_ path: String) -> Bool {
        var information = stat()
        guard stat(path, &information) == 0, (information.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        return access(path, X_OK) == 0
    }
}
