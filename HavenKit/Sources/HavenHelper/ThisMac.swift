import Foundation
import IOKit.ps
import IOKit.pwr_mgt

// The real Mac. macOS gives the setting for the sleep only to its own command `pmset`, and that
// command needs an administrator.
struct ThisMac: LidMac {
    private static let longestWait = Duration.seconds(3)

    var sleepIsOff: Bool {
        RootDomain.sleepIsOff
    }

    var lidIsClosed: Bool {
        RootDomain.lidIsClosed ?? false
    }

    var isOnCharger: Bool {
        let sources = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return IOPSGetProvidingPowerSourceType(sources)?.takeUnretainedValue() as String? == kIOPMACPowerKey
    }

    func setSleepOff(_ off: Bool) {
        let command = Process()
        command.executableURL = URL(filePath: "/usr/bin/pmset")
        command.arguments = ["disablesleep", off ? "1" : "0"]
        command.standardOutput = FileHandle.nullDevice
        command.standardError = FileHandle.nullDevice
        guard (try? command.run()) != nil else {
            return
        }

        // macOS takes the setting a moment after the end of the command. A command that hangs must
        // not stop the helper from its next check.
        let clock = ContinuousClock()
        let end = clock.now + Self.longestWait
        while command.isRunning || sleepIsOff != off, clock.now < end {
            usleep(20_000)
        }
        if command.isRunning {
            command.terminate()
        }
    }

    func sleepNow() {
        let connection = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard connection != 0 else {
            return
        }
        IOPMSleepSystem(connection)
        IOServiceClose(connection)
    }
}
