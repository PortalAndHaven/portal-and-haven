import Foundation
import HavenLink
import IOKit.ps

extension MacKind {
    // A Mac with a battery of its own is a laptop. The model name does not tell the kind: a new
    // Mac has a name such as "Mac16,1".
    static let ofThisMac: MacKind = {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        let hasItsOwnBattery = sources.contains { source in
            let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return description?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
        return hasItsOwnBattery ? .laptop : .desktop
    }()
}
