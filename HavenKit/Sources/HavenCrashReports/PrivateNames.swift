import CryptoKit
import Foundation

// The names that a crash report must not hold: the names of the sessions, the projects, the
// groups, the Havens and the devices, and the folders of the projects.
//
// A report of a crash goes at the next start of the process, and that start does not know the
// names of the run before. So the names of each run are also in a file next to the reports. No
// person can read a name in that file: it has a random salt and, for each name, the count of its
// characters and a hash of the salt with the name. The next start finds the names in a text with
// these hashes. The names of the run itself stay in memory as text.
public final class PrivateNames: @unchecked Sendable {
    // A shorter name is not removed. It can be a part of each word in a report.
    static let shortestName = 3
    static let mostNames = 5000
    static let longestName = 300
    static let mark = "…"

    private let lock = NSLock()
    private let salt = HashedNames.newSalt()
    private var file: URL?
    private var ofTheRunBefore: HashedNames?
    // The names of this run, for each part of the process that gives names.
    private var bySource: [String: Set<String>] = [:]

    init() {}

    // What removes the names from a text at this moment.
    var removal: NameRemoval {
        lock.withLock {
            NameRemoval(ofThisRun: namesOfThisRun, ofTheRunBefore: ofTheRunBefore)
        }
    }

    // Call this with the lock.
    private var namesOfThisRun: Set<String> {
        bySource.values.reduce(into: Set<String>()) { $0.formUnion($1) }
    }

    // Reads the hashes of the run before. Names that came before this call go to the file.
    func use(_ file: URL) {
        let stored = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(HashedNames.self, from: $0) }
        lock.withLock {
            self.file = file
            ofTheRunBefore = stored
            if !bySource.isEmpty {
                write()
            }
        }
    }

    // With the crash reports off, the names stay in memory only.
    func stopUsingTheFile() {
        lock.withLock {
            file = nil
        }
    }

    func remember(_ names: Set<String>, from source: String) {
        let kept = Set(names.lazy.filter { $0.count >= Self.shortestName }.map { String($0.prefix(Self.longestName)) })
        lock.withLock {
            guard bySource[source] != kept else {
                return
            }
            bySource[source] = kept
            write()
        }
    }

    // Call this with the lock. Without a file, the names stay in memory until `use`.
    private func write() {
        guard let file else {
            return
        }
        let hashed = HashedNames(salt: salt, namesInPlainText: namesOfThisRun.sorted().prefix(Self.mostNames))
        guard let data = try? JSONEncoder().encode(hashed) else {
            return
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    // The longest name goes first. So a name that is a part of a longer name leaves no rest.
    static func removed(_ names: Set<String>, from text: String) -> String {
        names.filter { $0.count >= shortestName }
            .sorted { ($0.count, $0) > ($1.count, $1) }
            .reduce(text) { $0.replacingOccurrences(of: $1, with: mark, options: .caseInsensitive) }
    }
}

// The two lists that remove the names from a text: the names of this run, and the hashes of the
// names of the run before.
struct NameRemoval {
    var ofThisRun: Set<String> = []
    var ofTheRunBefore: HashedNames?

    func removed(from text: String) -> String {
        let withoutTheNamesOfThisRun = PrivateNames.removed(ofThisRun, from: text)
        return ofTheRunBefore?.removed(from: withoutTheNamesOfThisRun) ?? withoutTheNamesOfThisRun
    }
}

// The names of one run in the form that the file has. A hash does not show its name. A person
// with the file can still test if one known name is in it.
struct HashedNames: Codable, Equatable {
    struct Name: Codable, Hashable {
        // The count of the characters of the name.
        var count: Int
        // SHA-256 of the salt and then the name in lowercase.
        var hash: Data
    }

    // The removal hashes each part of a text that has the length of a name. A longer text is cut,
    // so the removal of the names from one text stays far below one second.
    static let longestText = 2000

    var salt: Data
    var names: [Name]

    static func newSalt() -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    init(salt: Data, names: [Name]) {
        self.salt = salt
        self.names = names
    }

    init(salt: Data, namesInPlainText: some Sequence<String>) {
        self.salt = salt
        names = Set(namesInPlainText.map { name in
            let characters = Array(name)
            let bytes = characters.flatMap(Self.bytes)
            return Name(count: characters.count, hash: Self.hash(salt: salt, bytes[...]))
        }).sorted { ($0.count, $0.hash.base64EncodedString()) < ($1.count, $1.hash.base64EncodedString()) }
    }

    // One character in lowercase and in one fixed form, so "É" and "é" give the same bytes in
    // each way that Unicode can write them. Each character is changed by itself, so a place in the
    // text stays the same place.
    private static func bytes(of character: Character) -> [UInt8] {
        Array(String(character).lowercased().precomposedStringWithCanonicalMapping.utf8)
    }

    private static func hash(salt: Data, _ bytes: ArraySlice<UInt8>) -> Data {
        var hasher = SHA256()
        hasher.update(data: salt)
        bytes.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        return Data(hasher.finalize())
    }

    // Each part of the text whose hash is in the list becomes the mark. The longest names go
    // first. So a name that is a part of a longer name leaves no rest.
    func removed(from text: String) -> String {
        var hashesByCount: [Int: Set<Data>] = [:]
        for name in names where name.count >= PrivateNames.shortestName {
            hashesByCount[name.count, default: []].insert(name.hash)
        }
        guard !hashesByCount.isEmpty else {
            return text
        }

        let all = Array(text)
        let characters = all.prefix(Self.longestText)
        // The bytes of each character behind each other, and the place where each character starts.
        var bytes: [UInt8] = []
        var starts: [Int] = []
        for character in characters {
            starts.append(bytes.count)
            bytes += Self.bytes(of: character)
        }
        starts.append(bytes.count)

        // For each character: true when it is a part of a name that is found.
        var isName = [Bool](repeating: false, count: characters.count)
        // For each place: how many characters before it are a part of a found name.
        var namedBefore = [Int](repeating: 0, count: characters.count + 1)
        var found: [Range<Int>] = []
        for (count, hashes) in hashesByCount.sorted(by: { $0.key > $1.key }) where count <= characters.count {
            for index in isName.indices {
                namedBefore[index + 1] = namedBefore[index] + (isName[index] ? 1 : 0)
            }
            var start = 0
            while start + count <= characters.count {
                let part = start..<(start + count)
                // A part with a character of a longer name is no name anymore.
                guard namedBefore[part.upperBound] == namedBefore[part.lowerBound],
                      hashes.contains(Self.hash(salt: salt, bytes[starts[part.lowerBound]..<starts[part.upperBound]])) else {
                    start += 1
                    continue
                }
                found.append(part)
                for index in part {
                    isName[index] = true
                }
                start += count
            }
        }

        let isCut = all.count > characters.count
        guard !found.isEmpty || isCut else {
            return text
        }

        var result = ""
        var next = 0
        for part in found.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            result += String(characters[next..<part.lowerBound])
            result += PrivateNames.mark
            next = part.upperBound
        }
        result += String(characters[next...])
        // The rest of a text that is too long is not checked, so it does not stay.
        return isCut ? result + PrivateNames.mark : result
    }
}
