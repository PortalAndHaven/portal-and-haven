#if DEBUG
import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire
import ServiceManagement

// Launch arguments of Haven Dev for a check of the look without a click of a person:
//
// --panel-window           shows the menu bar panel in a normal window. A program cannot open the
//                          real panel without a mouse click. A click takes the pointer of the user.
// --ready-step             starts the first run at the step Ready, also without the permissions.
// --step <name>            starts the first run at the step ai-tools, connection, devices or ready.
// --sample-ai-tools <name> shows the AI tools in one state, with no look at this Mac and no
//                          change to a tool: found (the plugin is not added yet), on, off, more
//                          (three tools, two of them on), all (each tool, two of them on), none, failed, no-answer (no
//                          check gave an answer), one-no-answer (only Codex gave none), looking (the look never ends) or adding (the work on a plugin never ends).
// --settings-tab <name>    opens the settings at the start, with the tab general, ai-tools,
//                          devices, network, updates or advanced.
// --sample-mcp-access <name>
//                          shows "MCP access" with this value: off, only_look, look_and_change or
//                          look_change_and_remove.
// --shell-home=<folder>    uses the shell files in this folder for the haven command in the
//                          terminal. So a test changes no file of the user.
// --sample-updates         shows the tab "Updates" as a release shows it. A debug build has no
//                          update check, so its switches and its button are off without this.
// --update-ready <version> shows the question "Update ready" with this version one second after
//                          the start. "Restart and install" then only closes the question.
// --update-available <version>
//                          shows this version as an update that waits, one second after the
//                          start: the mark on the menu bar icon and the box in the panel. The
//                          button "Update…" then only closes the panel.
// --add-device             opens the window "Add a device" at the start.
// --pairing-stage <name>   shows that window in one state without a pairing: starting, code,
//                          confirm, done, stopped, wrong-codes or failed. The state code has the
//                          code of 6 numbers of the design and registers no Bonjour service.
// --pairing-share <time>   with --pairing-stage: the window "Share a session" in that state, for
//                          one_hour, four_hours or until_stopped.
// --sample-sharing         shows two people and one shared session, in place of the real ones.
// --sample-local-network <name>
//                          with --pairing-stage code: what macOS says about the Bonjour service,
//                          on or not-allowed.
// --pairing-link-file=<path>
//                          writes the link of each QR code to a file. A test client reads it in
//                          place of a camera.
// --sample-devices         shows three devices in each list, in place of the paired devices.
// --sample-local-portal <name>
//                          shows the row "This Mac" in one state: connected, not-connected or
//                          blocked.
// --sample-networks <name> shows these networks in place of the networks of the Mac: none, many
//                          (two home networks and a VPN, with the VPN app chosen), vpn-off (the
//                          VPN app chosen, no VPN and a home address that Haven cannot use),
//                          no-vpn (the VPN app chosen and no VPN) or in-use (the VPN app chosen,
//                          a VPN and a home address that Haven cannot use).
// --sample-login-items <name>
//                          shows Login Items in one state: needs-approval or error.
// --sample-icloud <name>   shows the notifications of the tab General in one state, with no
//                          request to iCloud: no-account or failed.
// --sample-awake <name>    shows "Keep this Mac awake" in one state, on a Mac with a lid: busy,
//                          always, never, needs-approval, not-possible, battery-low or too-hot.
//                          With no-lid it shows a Mac that has no lid. A click on the menu or on
//                          a switch still changes the settings of Haven Dev.
// --sample-file-access <name>
//                          shows the row "Open all files on this Mac" of the first run in one
//                          state, with no question to the daemon: allowed or not-allowed.
// --sample-notification-permission <name>
//                          shows the row "Show notifications" of the first run in one state,
//                          with no question of macOS: not-asked, allowed or refused.
// --sample-notification <name>
//                          shows one notification of Haven itself at the start: pairing, vpn-off
//                          or device-blocked. macOS shows it only when the user allowed
//                          notifications and Haven Dev is not the app in front.
// --sample-blocked-device <name>
//                          shows the box of the tab "Devices" about a device with this name that a
//                          different program added.
// --silent-notifications   gives no sound to a notification of Haven itself, for a test that
//                          must not disturb the user.
// --stay-connecting        keeps the state of the start: the app uses no answer of the daemon.
// --no-portal              shows the app as on a Mac without Portal.
// --problem                shows the message "That didn't work" at the start.
enum DebugLaunch {
    static let panelWindowID = "panel-check"

    static let showsAProblem = CommandLine.arguments.contains("--problem")
    static let notificationsAreSilent = CommandLine.arguments.contains("--silent-notifications")

    static let staysConnecting = CommandLine.arguments.contains("--stay-connecting")
    static let hidesPortal = CommandLine.arguments.contains("--no-portal")
    static let sampleBlockedDevice = value(after: "--sample-blocked-device")
    static let sampleMCPAccess = value(after: "--sample-mcp-access").flatMap(MCPAccess.init(rawValue:))

    static let sampleNetworks: [HavenNetwork]? = {
        func network(_ kind: AddressKind, _ address: String, _ interface: String, listens: Bool = true) -> HavenNetwork? {
            NetworkAddress(address).map { HavenNetwork(kind: kind, address: $0, interface: interface, isListening: listens) }
        }
        return switch value(after: "--sample-networks") {
        case "none": []
        case "many": [network(.homeNetwork, "192.168.1.20", "en0"), network(.homeNetwork, "192.168.1.21", "en7"), network(.vpn, "100.64.0.12", "utun4")].compactMap { $0 }
        case "vpn-off": [network(.homeNetwork, "192.168.1.20", "en0", listens: false)].compactMap { $0 }
        case "no-vpn": [network(.homeNetwork, "192.168.1.20", "en0")].compactMap { $0 }
        case "in-use": [network(.homeNetwork, "192.168.1.20", "en0", listens: false), network(.vpn, "100.64.0.10", "utun4")].compactMap { $0 }
        default: nil
        }
    }()

    // A sample with a VPN state needs the VPN app chosen. A sample must not change the settings
    // of Haven for that.
    static var sampleListensOnVPN: Bool {
        ["many", "vpn-off", "no-vpn", "in-use"].contains(value(after: "--sample-networks"))
    }

    static var sampleLoginItemStatus: SMAppService.Status? {
        switch value(after: "--sample-login-items") {
        case "needs-approval": .requiresApproval
        case "error": .notRegistered
        default: nil
        }
    }

    // macOS gives this text when it refuses an item.
    static var sampleLoginItemError: String? {
        value(after: "--sample-login-items") == "error" ? "Operation not permitted" : nil
    }

    static var sampleICloud: HavenModel.ICloudState? {
        switch value(after: "--sample-icloud") {
        case "no-account": .noAccount
        case "failed": .failed
        default: nil
        }
    }

    static let sampleAwake: (choice: AwakeChoice, state: AwakeState)? = {
        let always = AwakeChoice(time: .always, withLidClosed: true)
        return switch value(after: "--sample-awake") {
        case "busy": (.standard, AwakeState(hasLid: true))
        case "always": (always, AwakeState(hasLid: true))
        case "never": (AwakeChoice(time: .never, withLidClosed: false), AwakeState(hasLid: true))
        case "needs-approval", "not-possible": (always, AwakeState(hasLid: true, worksWithTheLidClosed: false))
        case "battery-low": (always, AwakeState(hasLid: true, limit: .batteryLow))
        case "too-hot": (always, AwakeState(hasLid: true, limit: .tooHot))
        case "no-lid": (AwakeChoice(time: .always, withLidClosed: false), AwakeState(hasLid: false))
        default: nil
        }
    }()

    static var sampleLidProblem: HavenModel.LidProblem? {
        switch value(after: "--sample-awake") {
        case "needs-approval": .needsApproval
        case "not-possible": .notPossible
        default: nil
        }
    }

    static var sampleFileAccess: Bool? {
        switch value(after: "--sample-file-access") {
        case "allowed": true
        case "not-allowed": false
        default: nil
        }
    }

    static var sampleNotificationPermission: HavenNotifications.Permission? {
        switch value(after: "--sample-notification-permission") {
        case "not-asked": .notAsked
        case "allowed": .allowed
        case "refused": .refused
        default: nil
        }
    }

    @MainActor
    static func showASampleNotification(with notifications: HavenNotifications) {
        switch value(after: "--sample-notification") {
        case "pairing": notifications.tellThatADeviceWantsToPair(name: "iPhone", kind: .iPhone)
        case "vpn-off": notifications.tellThatTheVPNIsOff(devicesReachTheHomeNetwork: true)
        case "device-blocked": notifications.tellThatADeviceWasBlocked(name: "iPhone")
        default: break
        }
    }

    static let sampleAIToolsName = value(after: "--sample-ai-tools")

    static let sampleAIToolsWithNoAnswer: [String] = switch sampleAIToolsName {
    case "no-answer": ["claude-code", "codex", "antigravity-cli", "opencode", "grok-build"]
    case "one-no-answer": ["codex"]
    default: []
    }

    static let sampleAITools: [AITools.Tool]? = switch sampleAIToolsName {
    case "found": [AITools.Tool(id: "claude-code", name: "Claude Code", isOn: true, hasPlugin: false)]
    case "on": [AITools.Tool(id: "claude-code", name: "Claude Code", isOn: true, hasPlugin: true)]
    case "off": [AITools.Tool(id: "claude-code", name: "Claude Code", isOn: false, hasPlugin: false)]
    case "more": [
        AITools.Tool(id: "claude-code", name: "Claude Code", isOn: true, hasPlugin: true),
        AITools.Tool(id: "codex", name: "Codex", isOn: true, hasPlugin: true),
        AITools.Tool(id: "antigravity-cli", name: "Antigravity CLI", isOn: false, hasPlugin: false),
    ]
    case "all": [
        AITools.Tool(id: "claude-code", name: "Claude Code", isOn: true, hasPlugin: true),
        AITools.Tool(id: "codex", name: "Codex", isOn: true, hasPlugin: true),
        AITools.Tool(id: "antigravity-cli", name: "Antigravity CLI", isOn: false, hasPlugin: false),
        AITools.Tool(id: "opencode", name: "OpenCode", isOn: false, hasPlugin: false),
        AITools.Tool(id: "grok-build", name: "Grok Build", isOn: false, hasPlugin: false),
    ]
    case "one-no-answer": [
        AITools.Tool(id: "claude-code", name: "Claude Code", isOn: true, hasPlugin: true),
        AITools.Tool(id: "antigravity-cli", name: "Antigravity CLI", isOn: false, hasPlugin: false),
    ]
    case "none", "no-answer", "looking": []
    case "failed": [AITools.Tool(id: "claude-code", name: "Claude Code", isOn: true, hasPlugin: false, couldNotAdd: true)]
    case "adding": [AITools.Tool(id: "claude-code", name: "Claude Code", isOn: true, hasPlugin: false, isBusy: true)]
    default: nil
    }

    static let shellHome = value(after: "--shell-home").map { URL(filePath: $0, directoryHint: .isDirectory) }

    static var settingsTab: String? {
        value(after: "--settings-tab")
    }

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

    // A sample of Portal on this Mac makes the row "This Mac" the third row, as in the designs.
    static let sampleDevices: [Device]? = {
        guard CommandLine.arguments.contains("--sample-devices") else {
            return nil
        }
        let devices = [
            Device(id: UUID(), name: "iPhone", kind: .iPhone, isConnected: true),
            Device(id: UUID(), name: "iPad", kind: .iPad, isConnected: false, lastSeen: Calendar.current.date(bySettingHour: 8, minute: 12, second: 0, of: .now)),
            Device(id: UUID(), name: "MacBook Air", kind: .mac, isConnected: false),
        ]
        return sampleLocalPortal == nil ? devices : Array(devices.prefix(2))
    }()

    static let sampleLocalPortal: LocalPortal? = switch value(after: "--sample-local-portal") {
    case "connected": LocalPortal(isConnected: true)
    case "not-connected": LocalPortal()
    case "blocked": LocalPortal(isBlocked: true)
    default: nil
    }

    static let sampleSharedSession = SessionID("tt4hmr22")!
    static let sampleSharedSessionName = "TT-412 payment retry"

    static let sampleSharing: Sharing? = {
        guard CommandLine.arguments.contains("--sample-sharing") else {
            return nil
        }
        let anna = Person(id: UUID(), name: "Anna's MacBook Air", kind: .mac, isConnected: true)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now)
        let lastSeen = yesterday.flatMap { Calendar.current.date(bySettingHour: 17, minute: 20, second: 0, of: $0) }
        let ben = Person(id: UUID(), name: "Ben's iPhone", kind: .iPhone, isConnected: false, lastSeen: lastSeen)
        let until = Calendar.current.date(bySettingHour: 10, minute: 41, second: 0, of: .now)
        return Sharing(people: [anna, ben], shares: [SessionShare(session: sampleSharedSession, person: anna.id, until: until, isLooking: true)])
    }()

    private static var sampleShareOfThePairing: NewShare? {
        guard let time = value(after: "--pairing-share").flatMap(ShareTime.init(rawValue:)) else {
            return nil
        }
        return NewShare(session: sampleSharedSession, time: time)
    }

    // True when the launch asks for one state of "Add a device". The window then starts no pairing.
    @MainActor
    static func showsAPairingStage(in model: HavenModel) -> Bool {
        let share = sampleShareOfThePairing
        let stage: PairingStage? = switch value(after: "--pairing-stage") {
        case "starting": .starting
        case "code": .code(sampleCode)
        case "confirm" where share != nil: .confirm(WaitingDevice(name: "Anna's MacBook Air", kind: .mac, checkNumber: CheckNumber(rawValue: "48219375")), code: nil)
        case "done" where share != nil: .done(name: "Anna's MacBook Air", kind: .mac)
        case "confirm": .confirm(WaitingDevice(name: "iPhone", kind: .iPhone, checkNumber: CheckNumber(rawValue: "48219375")), code: nil)
        case "confirm-older": .confirm(WaitingDevice(name: "iPhone", kind: .iPhone), code: nil)
        case "done": .done(name: "iPhone", kind: .iPhone)
        case "stopped": .stopped
        case "wrong-codes": .tooManyWrongCodes
        case "failed": .failed("Haven has no network address to use right now. Check that this Mac is on a network and that an address is turned on in Haven's settings.")
        default: nil
        }
        guard let stage else {
            return false
        }
        model.show(stage, sharing: share, localNetwork: value(after: "--sample-local-network") == "not-allowed" ? .notAllowed : .on)
        return true
    }

    // The code of the design: "482 936", which changes in 4:38. The link has the form of a real
    // one, so the QR code has the size of a real one.
    private static var sampleCode: PairingCode {
        var parts = URLComponents()
        parts.scheme = HavenVariant.current.portalLinkScheme
        parts.host = "pair"
        parts.queryItems = [
            URLQueryItem(name: "v", value: "1"),
            URLQueryItem(name: "haven", value: "6F0B5A9E-3C1D-4E8B-9A2F-7D6C5B4A3E21"),
            URLQueryItem(name: "name", value: "MacBook Pro"),
            URLQueryItem(name: "key", value: "Qm9udGpvdXIgdGVzdCBrZXkgb2YgdGhpcnR5IHR3byBieXRlcw"),
            URLQueryItem(name: "code", value: "c2FtcGxlIHBhaXJpbmcgY29kZSBvZiB0aGlydHkgdHdvIGJ5dGVz"),
            URLQueryItem(name: "port", value: "52731"),
            URLQueryItem(name: "home", value: "192.168.1.20"),
        ]
        return PairingCode(link: parts.url!, expiresAt: .now.addingTimeInterval(278), macCode: "482936", port: 52731)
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
