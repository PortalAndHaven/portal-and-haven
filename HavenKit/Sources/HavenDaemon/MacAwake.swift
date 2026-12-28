import Foundation
import HavenCore
import HavenLink
import IOKit.ps
import notify

// Keeps the Mac awake as the settings say. `AwakeDesk` has the rules. This reads the Mac, does what
// the desk decides and tells the clients.
final class MacAwake {
    // macOS waits minutes before it lets the Mac sleep. So a look each few seconds is enough. A
    // closed lid does not wait.
    private static let timeBetweenLooks = Duration.seconds(5)
    private static let timeBetweenLooksAtTheLid = Duration.seconds(1)

    private let readPower: () -> MacPower
    private let idle = AwakeHold()
    private let lid: LidHold?
    private var desk = AwakeDesk()
    private var pause = PauseAfterWork()
    // macOS writes to this when the charger goes in or out.
    let powerChanges: Int32?
    private(set) var nextLook = ContinuousClock.now

    // The daemon of a test has a home of its own or a sample Mac. It must not change how the lid of
    // the real Mac works.
    init(environment: [String: String]) {
        let isOfATest = [HavenVariable.home, HavenVariable.samplePower].contains { HavenVariable.ofATest($0, in: environment) != nil }
        lid = isOfATest ? nil : LidHold()
        readPower = Self.sample(environment) ?? MacPower.now

        var descriptor: Int32 = -1
        var token: Int32 = 0
        let result = notify_register_file_descriptor(kIOPSNotifyPowerSource, &descriptor, 0, &token)
        powerChanges = result == UInt32(NOTIFY_STATUS_OK) ? descriptor : nil
    }

    // A file with the state of a Mac, for a test and for a look at the drawings.
    private static func sample(_ environment: [String: String]) -> (() -> MacPower)? {
        guard let path = HavenVariable.ofATest(HavenVariable.samplePower, in: environment) else {
            return nil
        }
        return {
            let content = try? Data(contentsOf: URL(filePath: path))
            return content.flatMap { try? JSONDecoder().decode(MacPower.self, from: $0) } ?? MacPower()
        }
    }

    func powerChanged() {
        guard let powerChanges else {
            return
        }
        var token: Int32 = 0
        _ = read(powerChanges, &token, MemoryLayout<Int32>.size)
        nextLook = .now
    }

    func look(_ engine: HavenEngine, _ server: LinkServer, now: ContinuousClock.Instant = .now) {
        let settings = engine.state.settings
        let isAwake = pause.keepsAwake(engine.keepsTheMacAwake(), settings.awakeTime, now: now)
        let wish = AwakeDesk.Wish(isAwake: isAwake, withLidClosed: settings.awakeWithLidClosed)
        let power = readPower()
        let decision = desk.decide(
            wish,
            power: power,
            lidIsHeld: lid?.isHeld ?? true,
            warningIsOut: server.sleepWarningIsOut,
            now: now
        )

        if let limit = decision.newWarning {
            server.warnOfTheSleep(limit, now: now)
        }
        if decision.warningIsOver {
            server.sleepIsOver()
        }
        idle.set(decision.staysAwake)
        lid?.set(decision.holdsLid, hasExternalDisplay: power.hasExternalDisplay, now: now)
        server.show(AwakeState(
            hasLid: power.hasLid,
            worksWithTheLidClosed: lid?.works ?? true,
            limit: decision.limit,
            goesToSleep: decision.goesToSleep
        ))

        let looksAtTheLid = decision.holdsLid || wish.withLidClosed && settings.awakeTime != .never
        nextLook = now + (looksAtTheLid ? Self.timeBetweenLooksAtTheLid : Self.timeBetweenLooks)
    }
}

// With "While a session is busy", the Mac stays awake for some more minutes. A command ends, and the
// user of a device types the next one. A closed Mac would go to sleep in between.
struct PauseAfterWork {
    static let length = Duration.seconds(5 * 60)

    private var lastWork: ContinuousClock.Instant?

    mutating func keepsAwake(_ works: Bool, _ time: AwakeTime, now: ContinuousClock.Instant) -> Bool {
        guard time == .whileBusy else {
            lastWork = nil
            return works
        }
        if works {
            lastWork = now
            return true
        }
        return lastWork.map { $0.duration(to: now) < Self.length } ?? false
    }
}
