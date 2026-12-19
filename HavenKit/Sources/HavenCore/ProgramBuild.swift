import Foundation
import MachO

// The build of a program: the UUID that the linker writes into its file. The linker makes it from
// the content, so a change of the code gives a new UUID and the same code gives the same one.
//
// After an update of Haven, the background program of before the update still runs. The Haven app
// compares the build that runs with the build in the app, and starts the program again when the
// two differ. The version of the app cannot tell this, because two builds can have one version.
public enum ProgramBuild {
    // The build of the program that runs now. Nil for a program without a UUID.
    public static let ofThisProgram: String? = {
        for index in 0..<_dyld_image_count() {
            guard let header = _dyld_get_image_header(index), header.pointee.filetype == UInt32(MH_EXECUTE) else {
                continue
            }
            let length = MemoryLayout<mach_header_64>.size + Int(header.pointee.sizeofcmds)
            return build(inHeader: UnsafeRawBufferPointer(start: header, count: length))
        }
        return nil
    }()

    // The builds in a program file: one for each kind of processor that the file is for. Empty
    // when the file is no program.
    public static func builds(inProgramAt file: URL) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            return []
        }
        defer { try? handle.close() }

        return starts(of: handle).compactMap { start in
            guard let header = read(handle, from: start, count: MemoryLayout<mach_header_64>.size), header.count == MemoryLayout<mach_header_64>.size else {
                return nil
            }
            let commands = Int(header.withUnsafeBytes { $0.loadUnaligned(as: mach_header_64.self) }.sizeofcmds)
            guard commands <= largestCommands, let all = read(handle, from: start, count: header.count + commands) else {
                return nil
            }
            return all.withUnsafeBytes { build(inHeader: $0) }
        }
    }

    // Nil when the program that runs is the program in the app. Otherwise the reason for a new
    // start, for the log. An app that finds no build in its own file has nothing to compare.
    public static func reasonForANewStart(buildsInTheApp: [String], buildThatRuns: String?) -> String? {
        guard !buildsInTheApp.isEmpty else {
            return nil
        }
        guard let buildThatRuns else {
            return "It does not tell its build."
        }
        guard !buildsInTheApp.contains(buildThatRuns) else {
            return nil
        }
        return "It is build \(buildThatRuns), and the app has build \(buildsInTheApp.joined(separator: " and "))."
    }

    // The load commands of a program are a few thousand bytes. A larger number is no program.
    private static let largestCommands = 1024 * 1024

    // A file for more than one kind of processor starts with a list of its parts. Each number in
    // that list has its high byte first.
    private static func starts(of handle: FileHandle) -> [UInt64] {
        guard let top = read(handle, from: 0, count: 8), top.count == 8 else {
            return []
        }
        let magic = number(in: top, at: 0)
        guard magic == FAT_MAGIC || magic == FAT_MAGIC_64 else {
            return [0]
        }

        let wide = magic == FAT_MAGIC_64
        let count = Int(number(in: top, at: 4))
        let size = wide ? MemoryLayout<fat_arch_64>.size : MemoryLayout<fat_arch>.size
        guard count <= 16, let list = read(handle, from: 8, count: count * size), list.count == count * size else {
            return []
        }
        // The place of a part comes after its two processor numbers.
        return (0..<count).map { index in
            let place = index * size + 8
            return wide ? UInt64(number(in: list, at: place)) << 32 | UInt64(number(in: list, at: place + 4)) : UInt64(number(in: list, at: place))
        }
    }

    private static func number(in data: Data, at offset: Int) -> UInt32 {
        data.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    }

    private static func read(_ handle: FileHandle, from offset: UInt64, count: Int) -> Data? {
        guard (try? handle.seek(toOffset: offset)) != nil else {
            return nil
        }
        return try? handle.read(upToCount: count)
    }

    // The header of a program for a 64-bit processor, with its load commands behind it.
    private static func build(inHeader bytes: UnsafeRawBufferPointer) -> String? {
        let headerSize = MemoryLayout<mach_header_64>.size
        let commandSize = MemoryLayout<load_command>.size
        guard bytes.count >= headerSize else {
            return nil
        }
        let header = bytes.loadUnaligned(as: mach_header_64.self)
        guard header.magic == MH_MAGIC_64 else {
            return nil
        }

        var offset = headerSize
        for _ in 0..<header.ncmds {
            guard offset + commandSize <= bytes.count else {
                return nil
            }
            let command = bytes.loadUnaligned(fromByteOffset: offset, as: load_command.self)
            if command.cmd == UInt32(LC_UUID) {
                guard offset + commandSize + MemoryLayout<uuid_t>.size <= bytes.count else {
                    return nil
                }
                return UUID(uuid: bytes.loadUnaligned(fromByteOffset: offset + commandSize, as: uuid_t.self)).uuidString
            }
            guard command.cmdsize >= commandSize else {
                return nil
            }
            offset += Int(command.cmdsize)
        }
        return nil
    }
}
