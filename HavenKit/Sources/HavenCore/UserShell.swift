import Darwin

package enum UserShell {
    package static let fallback = "/bin/zsh"

    // The login shell of the user, from the user record of macOS. A program that launchd starts,
    // such as the daemon or an app, has no SHELL variable.
    package static func path() -> String? {
        var record = passwd()
        var found: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 4096)
        guard getpwuid_r(getuid(), &record, &buffer, buffer.count, &found) == 0, found != nil, let shell = record.pw_shell else {
            return nil
        }

        let path = String(cString: shell)
        return path.isEmpty ? nil : path
    }
}
