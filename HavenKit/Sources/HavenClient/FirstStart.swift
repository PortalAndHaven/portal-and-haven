import Foundation

// When Portal for the Mac shows "Connect Portal to your Mac" in place of its window: no Haven is
// paired, the Haven on this Mac gives no answer, and it never gave one to this Portal. A user
// who only quit Haven sees the offline state of the window and not this screen.
public struct FirstStart: Equatable, Sendable {
    // True after a try that found no Haven on this Mac. A new try keeps it until its result. So
    // the screen does not go away for the moment of a try.
    public private(set) var foundNoHaven = false
    // This Portal had a connection to the Haven on this Mac at some time.
    public private(set) var hadAHaven: Bool

    public init(hadAHaven: Bool) {
        self.hadAHaven = hadAHaven
    }

    // The next status of the connection to the Haven on this Mac.
    public mutating func took(_ status: HavenConnection.Status) {
        switch status {
        case .connecting:
            break
        case .connected:
            foundNoHaven = false
            hadAHaven = true
        case .offline:
            foundNoHaven = true
        // A Haven that does not accept this Portal is there. The window shows its reason.
        case .refused:
            foundNoHaven = false
        }
    }

    public func shows(pairedHavens: Int) -> Bool {
        foundNoHaven && !hadAHaven && pairedHavens == 0
    }
}
