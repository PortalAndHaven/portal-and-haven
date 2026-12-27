import Foundation
import HavenCore

// An update replaces the file of havend while the old havend still runs. From then on, macOS says that
// the signature of the old one is not valid. A session then takes no new connection from it. So the old
// one stops, and macOS starts the new one. The sessions go on.
struct OwnProgramFile {
    private let path: String
    private let known: ProgramFile
    private var lastLook: ProgramFile

    // Nil when the program does not find its own file.
    init?(path: String? = Bundle.main.executableURL?.resolvingSymlinksInPath().path(percentEncoded: false)) {
        guard let path, let file = ProgramFile(path: path) else {
            return nil
        }
        self.path = path
        known = file
        lastLook = file
    }

    // True when two looks in a row found the same new program. After the first look, the update can
    // still copy its files.
    mutating func isReplaced() -> Bool {
        guard let file = ProgramFile(path: path) else {
            return false
        }
        defer { lastLook = file }
        return file != known && file == lastLook && !ProgramBuild.builds(inProgramAt: URL(filePath: path)).isEmpty
    }
}
