import Foundation
import HavenLink

// What Haven knows of the Mac for the question if it stays awake.
struct MacPower: Codable, Equatable {
    enum Heat: Int, Codable, Comparable {
        case normal
        case fair
        case serious
        case critical

        static func < (first: Heat, second: Heat) -> Bool {
            first.rawValue < second.rawValue
        }
    }

    var hasLid = false
    var lidIsClosed = false
    var isOnCharger = true
    // The percentage of the battery. Nil for a Mac with no battery.
    var battery: Int?
    var heat = Heat.normal
    var hasExternalDisplay = false

    // With a charger and an external display, macOS itself keeps a closed MacBook awake.
    var staysAwakeByItself: Bool {
        hasLid && isOnCharger && hasExternalDisplay
    }
}

// Decides if Haven keeps the Mac awake, and if that also holds for a closed lid. It does not talk
// to macOS itself, and it has no clock: each call gets the time.
//
// The rules for a closed lid:
// 1. The user wants the Mac awake, also with its lid closed.
// 2. On battery, the Mac goes to sleep below 20% and when macOS reports serious heat.
// 3. On a charger, the Mac goes to sleep only at the highest heat that macOS reports. macOS makes a
//    hot Mac slower before that.
// 4. Before that sleep, the devices of the user get a warning. The Mac waits for it, but not long.
struct AwakeDesk {
    // Portal on a different Mac gets the warning through its own connection. It needs a moment.
    static let shortestWarning = Duration.seconds(2)
    static let longestWarning = Duration.seconds(20)

    struct Wish: Equatable {
        var isAwake: Bool
        var withLidClosed: Bool
    }

    struct Decision: Equatable {
        // The Mac does not go to sleep by itself.
        var staysAwake: Bool
        // The Mac does not go to sleep because of its closed lid.
        var holdsLid: Bool
        var limit: AwakeLimit?
        var goesToSleep: Bool
        // The devices must get a warning now.
        var newWarning: AwakeLimit?
        // The lid is open again, or the reason for the sleep is gone.
        var warningIsOver: Bool
    }

    private var holdsLid = false
    private var limit: AwakeLimit?
    private var warnedAt: ContinuousClock.Instant?

    // `lidIsHeld` says if macOS does what this desk decided. Without the approval of the user, a
    // closed Mac sleeps already. It then gives no warning.
    mutating func decide(_ wish: Wish, power: MacPower, lidIsHeld: Bool, warningIsOut: Bool, now: ContinuousClock.Instant) -> Decision {
        let wantsLid = wish.isAwake && wish.withLidClosed && power.hasLid
        limit = wantsLid ? Self.limit(of: power, before: limit) : nil

        var newWarning: AwakeLimit?
        let warnedBefore = warnedAt != nil
        if limit == nil || !power.lidIsClosed || power.staysAwakeByItself {
            warnedAt = nil
        } else if holdsLid, lidIsHeld, warnedAt == nil {
            warnedAt = now
            newWarning = limit
        }

        holdsLid = wantsLid && limit == nil || holdsLid && waitsForTheWarning(warningIsOut, now: now)
        return Decision(
            staysAwake: wish.isAwake && (warnedAt == nil || holdsLid),
            holdsLid: holdsLid,
            limit: limit,
            goesToSleep: warnedAt != nil,
            newWarning: newWarning,
            warningIsOver: warnedBefore && warnedAt == nil
        )
    }

    private func waitsForTheWarning(_ isOut: Bool, now: ContinuousClock.Instant) -> Bool {
        guard let warnedAt else {
            return false
        }
        return warnedAt.duration(to: now) < (isOut ? Self.shortestWarning : Self.longestWarning)
    }

    private static func limit(of power: MacPower, before: AwakeLimit?) -> AwakeLimit? {
        if !power.isOnCharger, let battery = power.battery, battery < AwakeLimit.lowestBattery {
            return .batteryLow
        }
        if power.heat >= (power.isOnCharger ? .critical : .serious) {
            return .tooHot
        }
        // A Mac that is a little cooler gets hot again at once. So it must cool down first.
        return before == .tooHot && power.heat > .fair ? .tooHot : nil
    }
}
