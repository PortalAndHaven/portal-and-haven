import Foundation
import IOKit.pwr_mgt

// The request to macOS that the Mac does not go to sleep by itself. The display can still go off.
// macOS drops the request when the daemon stops. `LidHold` is for a closed lid.
final class AwakeHold {
    private static let reason = "Haven keeps this Mac awake"

    private var assertion: IOPMAssertionID?

    var isOn: Bool {
        assertion != nil
    }

    func set(_ on: Bool) {
        if on {
            hold()
        } else {
            release()
        }
    }

    private func hold() {
        guard assertion == nil else {
            return
        }

        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            Self.reason as CFString,
            &id
        )
        if result == kIOReturnSuccess {
            assertion = id
        }
    }

    private func release() {
        guard let assertion else {
            return
        }
        IOPMAssertionRelease(assertion)
        self.assertion = nil
    }

    deinit {
        release()
    }
}
