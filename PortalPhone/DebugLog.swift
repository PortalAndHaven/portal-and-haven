#if DEBUG
import Foundation

// A debug build writes what the terminal view does to the file `debug.log` in the Documents
// folder of the app: each layout, each size of the engine and each block of output. A problem
// that shows only on a real iPhone can then be read from the file. This command gets the file:
// xcrun devicectl device copy from --device <id> --domain-type appDataContainer
//     --domain-identifier nl.roodfruit.portal.dev --source Documents/debug.log --destination <file>
nonisolated enum DebugLog {
    private static let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appending(path: "debug.log")
    private static let queue = DispatchQueue(label: "portal.debug-log")
    private static let start = Date.now
    private static let mostBytes = 1_000_000

    static func write(_ line: String) {
        let seconds = Date.now.timeIntervalSince(start)
        queue.async {
            let text = String(format: "%8.2f ", seconds) + line + "\n"
            let path = file.path(percentEncoded: false)
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
            guard size < mostBytes, let handle = FileHandle(forWritingAtPath: path) else {
                try? Data(text.utf8).write(to: file)
                return
            }
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        }
    }
}
#endif
