import Foundation
import HavenLink
import HavenWire

// One code of "Add a device" as the window shows it: the link in the QR code and the moment that
// the code stops.
struct PairingCode: Equatable {
    let link: URL
    let expiresAt: Date
    // The code of 6 numbers that a Mac types. Nil from a background program of before it.
    var macCode: String? = nil
    // The port of the listener of Haven. A Mac finds it through Bonjour.
    var port: UInt16? = nil

    // "482 936": two groups of three numbers, as the design shows them.
    var macCodeParts: (String, String)? {
        guard let macCode, macCode.count == 6 else {
            return nil
        }
        return (String(macCode.prefix(3)), String(macCode.suffix(3)))
    }
}

// A device that used the code and waits for the user.
struct WaitingDevice: Equatable {
    var name: String
    var kind: DeviceKind
    // The number that the device shows too. Nil for a device with a Portal of before this number.
    var checkNumber: CheckNumber?
    // Nil from a background program of before it.
    var candidate: Int?
}

// What the window "Add a device" shows.
enum PairingStage: Equatable {
    // The app asked the daemon for the first code.
    case starting
    case code(PairingCode)
    // A device used the code. The user must confirm it.
    case confirm(WaitingDevice, code: PairingCode?)
    case done(name: String, kind: DeviceKind)
    // Haven showed three codes and no device used one.
    case stopped
    // The daemon stopped the code after five wrong tries.
    case tooManyWrongCodes
    case failed(String)

    // The code that the daemon has now.
    var code: PairingCode? {
        switch self {
        case .code(let code): code
        case .confirm(_, let code): code
        case .starting, .done, .stopped, .tooManyWrongCodes, .failed: nil
        }
    }

    // True while a device waits for the user.
    var waitsForTheUser: Bool {
        if case .confirm = self {
            return true
        }
        return false
    }

    // True while the daemon has a pairing for this window.
    var isActive: Bool {
        switch self {
        case .starting, .code, .confirm: true
        case .done, .stopped, .tooManyWrongCodes, .failed: false
        }
    }
}
