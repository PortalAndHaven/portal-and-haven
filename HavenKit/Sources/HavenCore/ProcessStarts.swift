import Foundation

// A program that this process starts inherits the Mach exception ports of this process. The start
// of the crash reports has ports of its own for a moment, until `CrashReports` puts the old ports
// back. This lock keeps each start of a program out of that moment. With those ports, a crash of
// a started program would arrive at the crash handler of this process.
public enum ProcessStarts {
    private static let lock = NSLock()

    public static func withLock<Result>(_ body: () throws -> Result) rethrows -> Result {
        try lock.withLock(body)
    }
}
