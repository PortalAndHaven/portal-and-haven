// How much a page may load from its folder. A script can ask for files without an end. A page that loads
// itself again, such as a page with the status of a build, may load as much again after a minute.
public struct PageAllowance {
    static let mostFiles = 1000
    static let mostBytes = 200_000_000
    static let time = Duration.seconds(60)

    private var files = 0
    private var bytes = 0
    private let start: ContinuousClock.Instant

    public init(at start: ContinuousClock.Instant = .now) {
        self.start = start
    }

    public mutating func startAgainForAPage(at now: ContinuousClock.Instant = .now) {
        if now - start >= Self.time {
            self = PageAllowance(at: now)
        }
    }

    public mutating func allowsOneMoreFile() -> Bool {
        files += 1
        return files <= Self.mostFiles
    }

    public mutating func allowsMoreBytes(_ count: Int) -> Bool {
        bytes += count
        return bytes <= Self.mostBytes
    }
}
