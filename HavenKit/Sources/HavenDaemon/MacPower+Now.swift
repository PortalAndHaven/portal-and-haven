import CoreGraphics
import Foundation
import HavenHelper
import IOKit.ps
import notify

extension MacPower {
    static func now() -> MacPower {
        let lidIsClosed = RootDomain.lidIsClosed
        let source = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let isOnCharger = IOPSGetProvidingPowerSourceType(source)?.takeUnretainedValue() as String? == kIOPMACPowerKey

        return MacPower(
            hasLid: lidIsClosed != nil,
            lidIsClosed: lidIsClosed ?? false,
            isOnCharger: isOnCharger,
            battery: battery(in: source),
            heat: Heat(pressure: ThermalPressure.now()),
            // Only a closed Mac on a charger needs this. The question goes to a different program of
            // macOS, and the loop of the daemon waits for its answer.
            hasExternalDisplay: lidIsClosed == true && isOnCharger && hasExternalDisplay
        )
    }

    private static func battery(in info: CFTypeRef) -> Int? {
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for source in sources {
            let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            guard description?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else {
                continue
            }
            return description?[kIOPSCurrentCapacityKey] as? Int
        }
        return nil
    }

    private static var hasExternalDisplay: Bool {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else {
            return false
        }
        return displays[..<Int(count)].contains { CGDisplayIsBuiltin($0) == 0 }
    }
}

// The heat that macOS reports, as in `OSThermalNotification.h`. `ProcessInfo` has the same value, but
// it can need a run loop for a new value. The daemon has none.
private enum ThermalPressure {
    private static let token: Int32 = {
        var token: Int32 = 0
        notify_register_check("com.apple.system.thermalpressurelevel", &token)
        return token
    }()

    static func now() -> UInt64 {
        var level: UInt64 = 0
        notify_get_state(token, &level)
        return level
    }
}

extension MacPower.Heat {
    // The names of macOS for the levels are nominal, moderate, heavy, trapping and sleeping.
    init(pressure: UInt64) {
        switch pressure {
        case 0: self = .normal
        case 1: self = .fair
        case 2: self = .serious
        default: self = .critical
        }
    }
}
