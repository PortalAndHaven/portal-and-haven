import Foundation
import IOKit

// What macOS writes down about the sleep of the Mac. Each program can read it.
package enum RootDomain {
    // Nil for a Mac with no lid.
    package static var lidIsClosed: Bool? {
        flag("AppleClamshellState")
    }

    package static var sleepIsOff: Bool {
        flag("SleepDisabled") ?? false
    }

    private static func flag(_ name: String) -> Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
    }
}
