import Foundation

// One key of the row above the keyboard: a key that Portal has ready, or a key that the user made.
public enum RowKey: Identifiable, Hashable, Sendable {
    case ready(ReadyKey)
    case own(OwnKey)

    // The entry of the key in the stored list.
    public var id: String {
        switch self {
        case .ready(let key): key.rawValue
        case .own(let key): RowKeys.ownPrefix + key.id.uuidString
        }
    }

    // The name in the settings.
    public var name: String {
        switch self {
        case .ready(let key): key.name
        case .own(let key): key.combination.name
        }
    }

    // The name for VoiceOver. The word on a key is the name that the user gave it.
    public var spokenName: String {
        guard case .own(let key) = self, case .word(let word) = key.shows else {
            return name
        }
        return "\(word), \(name)"
    }

    public var repeats: Bool {
        switch self {
        case .ready(let key): key.repeats
        case .own(let key): key.combination.repeats
        }
    }

    public var ownKey: OwnKey? {
        guard case .own(let key) = self else {
            return nil
        }
        return key
    }
}

// The keys of the row above the keyboard, and the keys that the user made. The settings of the
// iPhone keep two lists of texts. The list of the row is older than the own keys. An older Portal
// reads it too, and it passes over each entry that it does not know. So an own key is there only
// as an entry with its id. The second list says what the own key does.
public struct RowKeys: Equatable, Sendable {
    static let ownPrefix = "own:"

    // The entries of the keys in the row, in the order of the row.
    private var row: [String]
    // Each key that the user made, also a key that is not in the row. The oldest key is first.
    private var ownKeys: [OwnKey]

    // The two values as the settings have them. Nil for a value that is not there. A damaged value
    // loses only the parts that nobody can read. The user can take each key out of the row, so an
    // empty list stays empty. A list with entries but without one key gives the standard keys, which
    // are different on the iPhone and on the iPad.
    public init(storedRow: Any? = nil, storedOwnKeys: Any? = nil, standard: [ReadyKey] = ReadyKey.standard) {
        var knownIDs: Set<UUID> = []
        ownKeys = Self.texts(in: storedOwnKeys)?
            .compactMap(OwnKey.init(stored:))
            .filter { knownIDs.insert($0.id).inserted } ?? []

        row = []
        let standard = standard.map(\.rawValue)
        guard let stored = Self.texts(in: storedRow) else {
            row = standard
            return
        }
        for entry in stored where !row.contains(entry) && key(of: entry) != nil {
            row.append(entry)
        }
        if row.isEmpty, !stored.isEmpty {
            row = standard
        }
    }

    // Nil for a value that is no list. A part of the list that is no text becomes an empty text, so
    // a list of only such parts does not look like the empty list of the user.
    private static func texts(in stored: Any?) -> [String]? {
        (stored as? [Any])?.map { $0 as? String ?? "" }
    }

    public var storedRow: [String] {
        row
    }

    public var storedOwnKeys: [String] {
        ownKeys.map(\.stored)
    }

    private func key(of entry: String) -> RowKey? {
        if let key = ReadyKey(rawValue: entry) {
            return .ready(key)
        }
        return ownKeys.map(RowKey.own).first { $0.id == entry }
    }

    // The keys in the row. A new value changes the order, or takes keys out of the row.
    public var inTheRow: [RowKey] {
        get { row.compactMap(key) }
        set { row = newValue.map(\.id).filter { key(of: $0) != nil } }
    }

    // The keys that the user can add: first the ready keys, then the own keys.
    public var more: [RowKey] {
        (ReadyKey.allCases.map(RowKey.ready) + ownKeys.map(RowKey.own)).filter { !row.contains($0.id) }
    }

    public mutating func add(_ key: RowKey) {
        guard !row.contains(key.id), self.key(of: key.id) != nil else {
            return
        }
        row.append(key.id)
    }

    // An own key stays in "More keys".
    public mutating func remove(_ key: RowKey) {
        row.removeAll { $0 == key.id }
    }

    // A new key comes at the end of the row. A changed key keeps its place, in the row or in
    // "More keys".
    public mutating func save(_ key: OwnKey) {
        if let index = ownKeys.firstIndex(where: { $0.id == key.id }) {
            ownKeys[index] = key
        } else {
            ownKeys.append(key)
            add(.own(key))
        }
    }

    public mutating func delete(_ key: OwnKey) {
        remove(.own(key))
        ownKeys.removeAll { $0.id == key.id }
    }
}
