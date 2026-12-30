import Darwin
import Foundation
import Synchronization

// Looks at a path that a client or a program gave, for the thread of the loop. A network disk that does
// not answer can keep a program waiting for minutes, and all sessions would wait too. So the look is on a
// different thread, and the loop waits only a moment for it.
enum DiskLook {
    static let longestWait = DispatchTimeInterval.seconds(2)
    // A look at a disk that does not answer cannot be stopped, so it keeps its thread.
    private static let mostWithoutAnAnswer = 16

    private struct Look {
        let place: String
        var isLate = false
    }

    private final class Answer<Value: Sendable>: Sendable {
        let value = Mutex<Value?>(nil)
        let isThere = DispatchSemaphore(value: 0)
    }

    private static let queue = DispatchQueue(label: "haven.disk-look", qos: .userInitiated, attributes: .concurrent)
    private static let running = Mutex<[UUID: Look]>([:])

    // Nil without an answer in time. While a look at the same place is late, a new one gives nil at once.
    static func answer<Value: Sendable>(for path: String, longest: DispatchTimeInterval = longestWait, _ look: @escaping @Sendable () -> Value) -> Value? {
        let place = place(of: path)
        let id = UUID()
        let mayStart = running.withLock { running in
            let late = running.values.filter(\.isLate)
            guard late.count < mostWithoutAnAnswer, !late.contains(where: { $0.place == place }) else {
                return false
            }
            running[id] = Look(place: place)
            return true
        }
        guard mayStart else {
            return nil
        }

        let answer = Answer<Value>()
        queue.async {
            let value = look()
            answer.value.withLock { $0 = value }
            _ = running.withLock { $0.removeValue(forKey: id) }
            answer.isThere.signal()
        }
        guard answer.isThere.wait(timeout: .now() + longest) == .success else {
            running.withLock { $0[id]?.isLate = true }
            return nil
        }
        return answer.value.withLock { $0 }
    }

    static func isLate(for path: String) -> Bool {
        running.withLock { $0.values.contains { $0.isLate && $0.place == place(of: path) } }
    }

    // The first folders of the path. All paths of one disk in `/Volumes` have the same place.
    static func place(of path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.prefix(parts.first == "Volumes" ? 2 : 4).joined(separator: "/")
    }
}

// Each function here can wait for a slow disk. So the thread of the loop calls them only through
// `DiskLook`.
enum GivenFolder {
    static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    static func isFile(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_mode & S_IFMT != S_IFDIR
    }

    // One form for each folder, so two ways to write the same folder are equal: no link in the path, no dots
    // and no slash at the end.
    static func clean(_ folder: String) -> String {
        let path = URL(filePath: folder, directoryHint: .isDirectory).resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    // The same with only the text of the path, so a link stays.
    static func withoutDots(_ folder: String) -> String {
        var parts: [Substring] = []
        for part in folder.split(separator: "/") where part != "." {
            if part == ".." {
                _ = parts.popLast()
            } else {
                parts.append(part)
            }
        }
        return "/\(parts.joined(separator: "/"))"
    }

    // The folders that a client can choose for a new project. A hidden folder and an app are left out. The
    // list never looks inside a folder of the list. macOS asks the user for permission when a program looks
    // inside a folder such as Documents. A disk that does not answer is left out too, so `/Volumes` still
    // shows the other disks.
    static func names(in folder: String) -> [String]? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else {
            return nil
        }
        return names
            .filter { name in
                guard !name.hasPrefix("."), (name as NSString).pathExtension != "app" else {
                    return false
                }
                let path = folder == "/" ? "/\(name)" : "\(folder)/\(name)"
                return DiskLook.answer(for: path) { isFolder(path) && !isHidden(path) } == true
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func isHidden(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_flags & UInt32(UF_HIDDEN) != 0
    }
}
