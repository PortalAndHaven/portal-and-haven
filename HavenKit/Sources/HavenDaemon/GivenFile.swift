import Darwin
import Foundation
import HavenWire

// Why Haven gives no file. The user of Portal reads these texts. They name no file and no path.
enum FileReadError: Error, Equatable, CustomStringConvertible {
    case notFound
    case folder
    case noRegularFile
    case tooLarge
    case notAllowed
    case changed
    case notReadable
    case takesTooLong
    case tooManyAtTheSameTime

    var description: String {
        switch self {
        case .notFound: "This file can't be found. It may have been moved or deleted."
        case .folder: "This is a folder. Only files can be opened."
        case .noRegularFile: "Only files can be opened, and this isn't one."
        case .tooLarge: "This file is too large to open. The limit is 50 MB."
        case .notAllowed: "Haven isn't allowed to open this file."
        case .changed: "This file changed while it was opening. Try again."
        case .notReadable: "Something went wrong while opening this file. Try again."
        case .takesTooLong: "This file takes too long to open. Try again in a moment."
        case .tooManyAtTheSameTime: "Haven is still opening other files. Try again in a moment."
        }
    }

    // macOS gives "not permitted" for a folder such as Documents that the user did not allow, and
    // "permission denied" for a file that belongs to somebody else.
    init(code: Int32) {
        self = switch code {
        case ENOENT, ENOTDIR, ELOOP, ENAMETOOLONG: .notFound
        case EACCES, EPERM: .notAllowed
        default: .notReadable
        }
    }
}

// A file that the user chose by its path in the terminal of a session. Each function here can wait
// for a slow disk, for iCloud or for a question of macOS to the user. So none of them may run on
// the thread of the loop: see `FileReader`.
struct GivenFile: Sendable {
    // As the client sent it. It can be each text.
    let path: String
    // The program that the keeper started. Nil for a session that ended.
    let program: pid_t?
    let folderOfTheSession: String
    let home: String

    // Reads one piece. It opens the file again for each piece, so nothing stays open for a client
    // that goes away.
    func piece(_ request: ReadFile) throws(FileReadError) -> LinkFilePiece {
        let (path, found) = try find()
        guard request.onlyPath != true else {
            return LinkFilePiece(request: request.request, name: Self.name(of: path), size: Int(found.st_size), version: Self.version(of: found), bytes: Data(), isLast: true, path: path)
        }
        try Self.check(found)
        // Without O_NONBLOCK, the open of a pipe waits for a program that writes to it. The file
        // can become a pipe between the check and the open. A path that has no links anymore must not get
        // one in that time: the client checks if this path is in the folder of a page.
        let noLinks = Self.hasSteps(self.path) ? O_NOFOLLOW_ANY : 0
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC | noLinks)
        guard descriptor >= 0 else {
            throw FileReadError(code: errno)
        }
        defer { close(descriptor) }

        let info = try Self.info(of: descriptor)
        try Self.check(info)
        let version = Self.version(of: info)
        let size = Int(info.st_size)
        guard request.version == nil || request.version == version, (0...size).contains(request.offset) else {
            throw .changed
        }

        let count = min(size - request.offset, ReadFile.largestPiece)
        let bytes = try Self.read(count, from: descriptor, at: request.offset)
        // A program can write to the file during the read.
        guard bytes.count == count, Self.version(of: try Self.info(of: descriptor)) == version else {
            throw .changed
        }
        return LinkFilePiece(
            request: request.request,
            name: Self.name(of: path),
            size: size,
            version: version,
            bytes: bytes,
            isLast: request.offset + count == size,
            path: request.offset == 0 ? path : nil
        )
    }

    // MARK: - The path

    // The first path that exists. A link leads to its file.
    private func find() throws(FileReadError) -> (path: String, info: stat) {
        var problem = FileReadError.notFound
        for path in paths() {
            var info = stat()
            guard stat(path, &info) == 0 else {
                if problem == .notFound {
                    problem = FileReadError(code: errno)
                }
                continue
            }
            return (Self.withoutSteps(path), info)
        }
        throw problem
    }

    // "/shop/app/../README.md" is "/shop/README.md". The user of Portal on the same Mac sees this path
    // in the app that opens the file.
    private static func withoutSteps(_ path: String) -> String {
        guard hasSteps(path), let resolved = realpath(path, nil) else {
            return path
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func hasSteps(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0 == "." || $0 == ".." }
    }

    private static func name(of path: String) -> String {
        (path as NSString).lastPathComponent
    }

    // A program such as Claude Code shows a path from the folder that it uses. In a terminal, that
    // folder is of the program in front or of the shell, and `cd` changes it.
    private func paths() -> [String] {
        // The system calls would read only the text before such a character.
        guard !path.isEmpty, !path.utf8.contains(0) else {
            return []
        }
        if path.hasPrefix("/") {
            return [path]
        }
        if path == "~" || path.hasPrefix("~/") {
            return [home + path.dropFirst()]
        }
        var folders: [String] = []
        if let program {
            folders = [ProgramFolder.ofTheProgramInFront(in: program), ProgramFolder.current(of: program)].compactMap { $0 }
        }
        var seen: Set<String> = []
        return (folders + [folderOfTheSession]).filter { seen.insert($0).inserted }.map { "\($0)/\(path)" }
    }

    // MARK: - The file

    private static func info(of descriptor: Int32) throws(FileReadError) -> stat {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            throw FileReadError(code: errno)
        }
        return info
    }

    private static func check(_ info: stat) throws(FileReadError) {
        switch info.st_mode & S_IFMT {
        case S_IFREG: break
        case S_IFDIR: throw .folder
        default: throw .noRegularFile
        }
        guard info.st_size <= ReadFile.largestFile else {
            throw .tooLarge
        }
    }

    // A program that replaces a file gives it a new number. A program that writes to the file gives
    // it a new time.
    private static func version(of info: stat) -> String {
        "\(info.st_dev).\(info.st_ino).\(info.st_size).\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
    }

    // Fewer bytes than `count` when the file became shorter.
    private static func read(_ count: Int, from descriptor: Int32, at offset: Int) throws(FileReadError) -> Data {
        var bytes = Data(count: count)
        var done = 0
        while done < count {
            let result = bytes.withUnsafeMutableBytes { buffer in
                pread(descriptor, buffer.baseAddress! + done, count - done, off_t(offset + done))
            }
            if result > 0 {
                done += result
            } else if result == 0 {
                break
            } else if errno != EINTR {
                throw FileReadError(code: errno)
            }
        }
        return bytes.prefix(done)
    }
}

// The folder that a program uses now.
enum ProgramFolder {
    // The program that reads the keyboard of the terminal, such as Claude Code in a shell.
    static func ofTheProgramInFront(in program: pid_t) -> String? {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, program]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&name, u_int(name.count), &info, &size, nil, 0) == 0, size > 0, info.kp_eproc.e_tpgid > 0 else {
            return nil
        }
        // The number of a process group is the number of its first process.
        return current(of: info.kp_eproc.e_tpgid)
    }

    // Nil for a process that is gone and for a process of a different user.
    static func current(of process: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard process > 0, proc_pidinfo(process, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else {
            return nil
        }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }
}
