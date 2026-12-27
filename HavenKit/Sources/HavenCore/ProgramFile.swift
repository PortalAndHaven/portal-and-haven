import Darwin

// The file of a program at one moment. An update of an app puts a different file at the same path.
package struct ProgramFile: Equatable, Sendable {
    private let device: Int32
    private let number: UInt64
    private let changedAt: Int
    private let changedAtNanoseconds: Int

    // Nil when no file is there. An update can move the old app away before it puts the new one in place.
    package init?(path: String) {
        var info = stat()
        guard stat(path, &info) == 0 else {
            return nil
        }
        device = info.st_dev
        number = info.st_ino
        changedAt = info.st_mtimespec.tv_sec
        changedAtNanoseconds = info.st_mtimespec.tv_nsec
    }
}
