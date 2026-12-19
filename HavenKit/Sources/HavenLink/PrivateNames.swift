import Foundation

// The names that a crash report must not hold. Each process with crash reports gives its names to
// `CrashReports`, which removes them from the texts of a report. See "Crash reports" in
// `docs/haven-design.md`.

public extension Project {
    // The name, the folder with its last part, and the name of each group. The folder of the
    // project "Home folder" ends with the account name of the user.
    var privateNames: [String] {
        [name, folder, URL(filePath: folder).lastPathComponent] + (groups ?? []).map(\.name)
    }
}

public extension SessionSummary {
    // Each name that the session has or had, its folder and the text that its AI tool reports.
    var privateNames: [String] {
        [name, nameOfTheUser, activityText].compactMap { $0 } + earlierNames + [folder]
    }
}
