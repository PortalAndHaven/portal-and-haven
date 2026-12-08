#if DEBUG
import Foundation
import HavenLink

// Launch arguments of Haven Dev for a check of the look without a click of a person:
//
// --panel-window           shows the menu bar panel in a normal window. A program cannot open the
//                          real panel without a mouse click. A click takes the pointer of the user.
// --ready-step             starts the first run at the step Ready, also without the permissions.
// --step <name>            starts the first run at the step connection, devices or ready.
// --add-device             opens the window "Add a device" at the start.
// --pairing-stage <name>   shows that window in one state without a pairing: confirm, done,
//                          stopped, wrong-codes or failed.
// --pairing-link-file=<path>
//                          writes the link of each QR code to a file. A test client reads it in
//                          place of a camera.
// --sample-devices         shows three devices in each list, in place of the paired devices.
enum DebugLaunch {
    static let panelWindowID = "panel-check"

    static var showsPanelWindow: Bool {
        CommandLine.arguments.contains("--panel-window")
    }

    static var firstRunStep: String? {
        CommandLine.arguments.contains("--ready-step") ? "ready" : value(after: "--step")
    }

    static var opensAddDevice: Bool {
        CommandLine.arguments.contains("--add-device") || value(after: "--pairing-stage") != nil
    }

    static var pairingLinkFile: URL? {
        value(after: "--pairing-link-file").map { URL(filePath: $0) }
    }

    // --sample-devices shows three devices in each list in place of the devices of the daemon.
    static let sampleDevices: [Device]? = CommandLine.arguments.contains("--sample-devices")
        ? [
            Device(id: UUID(), name: "iPhone", kind: .iPhone, isConnected: true),
            Device(id: UUID(), name: "iPad", kind: .iPad, isConnected: false, lastSeen: Calendar.current.date(bySettingHour: 8, minute: 12, second: 0, of: .now)),
            Device(id: UUID(), name: "MacBook Air", kind: .mac, isConnected: false),
        ]
        : nil

    // True when the launch asks for one state of "Add a device". The window then starts no pairing.
    @MainActor
    static func showsAPairingStage(in model: HavenModel) -> Bool {
        let stage: PairingStage? = switch value(after: "--pairing-stage") {
        case "confirm": .confirm(name: "iPhone", kind: .iPhone, code: nil)
        case "done": .done(name: "iPhone", kind: .iPhone)
        case "stopped": .stopped
        case "wrong-codes": .tooManyWrongCodes
        case "failed": .failed("Haven listens on no network. Choose a network in the settings of Haven first.")
        default: nil
        }
        guard let stage else {
            return false
        }
        model.show(stage)
        return true
    }

    // The value can follow as the next argument or after "=". A path must use "=". macOS takes
    // an argument that is a path as a file to open. The app then shows no window.
    private static func value(after argument: String) -> String? {
        let arguments = CommandLine.arguments
        if let joined = arguments.first(where: { $0.hasPrefix("\(argument)=") }) {
            return String(joined.dropFirst(argument.count + 1))
        }
        guard let index = arguments.firstIndex(of: argument), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }
}
#endif
