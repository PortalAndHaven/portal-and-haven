import Foundation
import HavenCore
import HavenHelper

// Keeps a MacBook awake while its lid is closed. `AwakeHold` cannot do that: it stops only the sleep
// of a Mac that nobody uses. macOS gives the setting for the lid only to an administrator. So the
// helper of Haven sets it, after the user approved the helper one time in Login Items.
//
// The helper lets the Mac go by itself when it hears nothing for some seconds. So havend does nothing
// at its own end: a new start, for example after an update, continues the hold.
//
// The loop of the daemon uses this. Only `connection` also changes on a thread of macOS.
final class LidHold: @unchecked Sendable {
    private static let timeBetweenRequests = Duration.seconds(5)
    // The user can approve the helper at each moment.
    private static let timeBetweenTries = Duration.seconds(2)
    // The helper needs a moment for the first request. So one look that finds a Mac that is not held
    // is no failure.
    private static let looksBeforeAFailure = 3

    private var isOn = false
    private var nextRequest = ContinuousClock.now
    private var looksWithNoHold = 0
    private let lock = NSLock()
    private var connection: NSXPCConnection?

    // macOS itself says it, and not the helper.
    var isHeld: Bool {
        RootDomain.sleepIsOff
    }

    // False when the Mac still goes to sleep when its lid closes.
    var works: Bool {
        looksWithNoHold < Self.looksBeforeAFailure
    }

    // The daemon calls this again and again.
    func set(_ on: Bool, hasExternalDisplay: Bool, now: ContinuousClock.Instant) {
        guard on else {
            if isOn {
                ask(false, hasExternalDisplay: hasExternalDisplay)
            }
            isOn = false
            looksWithNoHold = 0
            nextRequest = now
            return
        }

        isOn = true
        let isHeld = isHeld
        looksWithNoHold = isHeld ? 0 : looksWithNoHold + 1
        // After an update of Haven, the helper starts again and lets the Mac go for a moment.
        let wasJustLost = looksWithNoHold == 1
        guard wasJustLost || now >= nextRequest else {
            return
        }
        nextRequest = now + (isHeld ? Self.timeBetweenRequests : Self.timeBetweenTries)
        ask(true, hasExternalDisplay: hasExternalDisplay)
    }

    // The answer is not necessary: the next look asks macOS itself.
    private func ask(_ on: Bool, hasExternalDisplay: Bool) {
        let service = openConnection().remoteObjectProxyWithErrorHandler { _ in } as? any LidService
        if on {
            service?.keepAwake(hasExternalDisplay: hasExternalDisplay) { _ in }
        } else {
            service?.letGo(hasExternalDisplay: hasExternalDisplay) { _ in }
        }
    }

    // macOS ends a connection to a helper that the user did not approve. The next request then needs
    // a new one.
    private func openConnection() -> NSXPCConnection {
        lock.withLock {
            if let connection {
                return connection
            }
            let new = NSXPCConnection(machServiceName: HavenIdentifiers.helper, options: .privileged)
            new.remoteObjectInterface = NSXPCInterface(with: LidService.self)
            new.invalidationHandler = { [weak self, weak new] in
                self?.forget(new)
            }
            new.resume()
            connection = new
            return new
        }
    }

    private func forget(_ ended: NSXPCConnection?) {
        lock.withLock {
            if connection === ended {
                connection = nil
            }
        }
    }
}
