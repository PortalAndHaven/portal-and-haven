import Foundation
import HavenCore
import HavenLink
import HavenNoise

// One Haven that this device is paired with. The settings of the app keep this part. The keys
// are in the keychain.
//
// Portal for the iPhone stored this before Portal for the Mac had it. So the names of the fields
// must stay: a new build reads the list of an older build.
public struct PairedHaven: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var addresses: [HavenAddress]
    public var port: UInt16
    // About the time of the last message of the Haven. Nil before the first connection.
    public var lastSeen: Date?
    // The id of this device in the list of devices of the Haven. Nil until Haven told it.
    public var device: UUID?
    // The ids of this device from earlier pairings with the same Haven. Those entries cannot
    // connect anymore, because their key is gone. Portal removes them from the list of Haven.
    public var replacedDevices: [UUID]?
    // Nil until Haven told it.
    public var macKind: MacKind?
    // The name of the Mac on the local network, such as "MacBook.local". Nil until Haven told it.
    public var localName: String?
    // True for the Haven of a different person, who shares a session. It comes from the code of the pairing
    // or from the Haven. The Haven cannot take it back: only a new pairing makes it a Haven of the user.
    public var onlyShares: Bool?

    public var isOfAnotherPerson: Bool {
        onlyShares == true
    }

    public init(id: UUID, name: String, addresses: [HavenAddress], port: UInt16) {
        self.id = id
        self.name = name
        self.addresses = addresses
        self.port = port
    }

    // The addresses came from the Haven before this device knew whose it is.
    public mutating func becomesTheHavenOfAnotherPerson() {
        onlyShares = true
        addresses = addresses.thatAnotherPersonCanHave
    }

    public func route(device key: NoisePrivateKey, haven: NoisePublicKey) -> DeviceRoute {
        var route = DeviceRoute(addresses: addresses, localName: localName, port: port, haven: haven, key: key)
        route.isOfAnotherPerson = isOfAnotherPerson
        return route
    }
}

extension [HavenAddress] {
    // Portal tries each address one after the other, so a changed Haven must not give a long list.
    private static var most: Int { 16 }

    var thatAnotherPersonCanHave: [HavenAddress] {
        Array(filter(\.address.canBeOfAnotherPerson).prefix(Self.most))
    }
}

// The list of the paired Havens in the settings of the app.
public struct PairedHavenStore {
    // The name of the setting since the first build of Portal for the iPhone.
    static let firstKey = "pairedHavens"
    // On the Mac, the setting has a new name since 0.7.1, together with the keys of the Havens. An older
    // Portal does not find those keys, and it would remove each Haven from its list.
    #if os(macOS)
    static let key = "\(firstKey)-2"
    #else
    static let key = firstKey
    #endif

    private let settings: UserDefaults

    public init(settings: UserDefaults = .standard) {
        self.settings = settings
    }

    // An empty list when the setting is missing or cannot be read.
    public func load() -> [PairedHaven] {
        #if os(macOS)
        if settings.data(forKey: Self.key) == nil, let before = settings.data(forKey: Self.firstKey) {
            settings.set(before, forKey: Self.key)
            settings.removeObject(forKey: Self.firstKey)
        }
        #endif
        return settings.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([PairedHaven].self, from: $0) } ?? []
    }

    public func save(_ havens: [PairedHaven]) {
        settings.set(try? JSONEncoder().encode(havens), forKey: Self.key)
    }
}

// The wrong codes of 6 numbers in one open sheet "Add a Haven". A false Haven on the network can
// say "wrong code" for each code. Without a limit it would collect guesses for ever. So Portal
// stops after three, and the user must open the sheet again. One search can meet more than one Haven
// that gets a guess, and each one counts. A search that found no Haven does not count, and it does
// not start the count again: a false Haven could otherwise mix the two.
public struct CodeTries: Equatable, Sendable {
    public static let limit = 3

    public private(set) var wrongCodes = 0

    public init() {}

    public var isStopped: Bool {
        wrongCodes >= Self.limit
    }

    public var left: Int {
        max(0, Self.limit - wrongCodes)
    }

    public mutating func wrongCode(guesses: Int) {
        wrongCodes += max(1, guesses)
    }
}
