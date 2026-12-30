import Foundation
import HavenClient
import HavenCore
import HavenLink

// The settings that the haven tool and the MCP server show and change, with the names that a person
// types. A setting of Portal starts with `portal-`.
//
// A few settings are not here, because the Haven app and Portal keep them for themselves: the start
// at login, the updates, and the crash reports of Haven.
enum HavenSetting: String, CaseIterable, Sendable {
    case name
    case keepMacAwake = "keep-mac-awake"
    case keepAwakeWithLidClosed = "keep-mac-awake-lid-closed"
    case sendNotifications = "send-notifications"
    case removeFiles = "remove-files"
    case homeNetwork = "home-network"
    case vpn
    case mcpAccess = "mcp-access"
    case colorsAndFont = "colors-and-font"

    // A device can change only these. The user changes the others at the Mac with Haven.
    var canChangeFromADifferentMac: Bool {
        switch self {
        case .name, .keepMacAwake, .keepAwakeWithLidClosed, .colorsAndFont: true
        case .sendNotifications, .removeFiles, .homeNetwork, .vpn, .mcpAccess: false
        }
    }

    var about: String {
        switch self {
        case .name: "The name of this Haven in Portal."
        case .keepMacAwake: "When Haven keeps the Mac awake."
        case .keepAwakeWithLidClosed: "Also keep a MacBook awake while its lid is closed. It still goes to sleep if its battery drops below \(AwakeLimit.lowestBattery)% or it gets too hot."
        case .sendNotifications: "Send notifications to the devices."
        case .removeFiles: "When Haven removes the files that Portal sent for a session, after its end."
        case .homeNetwork: "Devices can connect on the home network. To turn this on, use Haven's settings."
        case .vpn: "Devices can connect through a VPN. To turn this on, use Haven's settings."
        case .mcpAccess: "What AI tools can do through the MCP server of Haven. To give them more access, use Haven's settings."
        case .colorsAndFont: "The colors and the font of the terminals in Portal: the Ghostty config of the Mac, or a theme of Portal."
        }
    }

    var options: [String]? {
        switch self {
        case .name: nil
        case .keepMacAwake: AwakeTime.allCases.map(\.rawValue.dashed)
        case .keepAwakeWithLidClosed, .sendNotifications, .homeNetwork, .vpn: OnOff.options
        case .removeFiles: FileRemoval.allCases.map(\.rawValue.dashed)
        case .mcpAccess: MCPAccess.allCases.map(\.rawValue.dashed)
        case .colorsAndFont: ColorsAndFont.allCases.map(\.rawValue.dashed)
        }
    }
}

enum PortalSetting: String, CaseIterable, Sendable {
    case newSession = "portal-new-session"
    case notifyNeedsInput = "portal-notify-needs-input"
    case notifyDone = "portal-notify-done"
    case showHavenName = "portal-show-haven-name"
    case lock = "portal-lock"
    case textSize = "portal-text-size"
    case crashReports = "portal-crash-reports"

    var about: String {
        switch self {
        case .newSession: "The template that a new session starts with, or \"\(SentPortalSettings.asksEveryTime)\"."
        case .notifyNeedsInput: "A notification on this Mac when a session needs input."
        case .notifyDone: "A notification on this Mac when a session is done."
        case .showHavenName: "A notification on this Mac shows the name of the Haven."
        case .lock: "Lock Portal on this Mac with Touch ID or the password. macOS asks the user to confirm a change."
        case .textSize: "The text size of the terminals in Portal on this Mac, from \(Int(SentPortalSettings.textSizes.lowerBound)) to \(Int(SentPortalSettings.textSizes.upperBound))."
        case .crashReports: "Send crash reports of Portal. To turn this on, use Portal's settings."
        }
    }

    func options(_ settings: PortalSettings) -> [String]? {
        switch self {
        case .newSession: [SentPortalSettings.asksEveryTime] + settings.newSessionChoices
        case .notifyNeedsInput, .notifyDone, .showHavenName, .lock, .crashReports: OnOff.options
        case .textSize: nil
        }
    }
}

enum OnOff {
    static let options = ["on", "off"]

    static func text(_ isOn: Bool) -> String {
        isOn ? "on" : "off"
    }

    static func value(_ text: String) -> Bool? {
        switch text.lowercased() {
        case "on", "true", "yes": true
        case "off", "false", "no": false
        default: nil
        }
    }
}

private extension String {
    // The stored form of a choice has the character "_", and the words of the command line have "-".
    var dashed: String {
        replacingOccurrences(of: "_", with: "-")
    }
}

extension HavenWork {
    var paths: HavenPaths { .standard() }

    // Without Portal, the list has only the settings of Haven. `problem` then tells why.
    func settings() async throws -> (list: [SettingView], problem: String?) {
        let settings = try await link.connection.settings()
        let snapshot = link.snapshot
        var list = HavenSetting.allCases.compactMap { setting in
            Self.value(of: setting, settings, snapshot).map { SettingView(name: setting.rawValue, value: $0, about: setting.about, options: setting.options) }
        }
        // Portal on this Mac has its settings for each Haven that it shows.
        guard link.place.isThisMac else {
            return (list, nil)
        }
        do {
            let socket = paths.portalSocket
            let portal = try await onAThread { try PortalSocket.settings(at: socket) }
            list += PortalSetting.allCases.compactMap { setting in
                Self.value(of: setting, portal).map { SettingView(name: setting.rawValue, value: $0, about: setting.about, options: setting.options(portal)) }
            }
            return (list, nil)
        } catch PortalSocketError.portalIsNotOpen {
            return (list, "Portal isn't open on this Mac, so its settings aren't in this list.")
        }
    }

    // Nil for a setting that a Haven of an older version does not have.
    private static func value(of setting: HavenSetting, _ settings: HavenSettings, _ snapshot: HavenSnapshot) -> String? {
        switch setting {
        case .name: snapshot.haven?.name
        case .keepMacAwake: settings.awakeTime.rawValue.dashed
        case .keepAwakeWithLidClosed: snapshot.awake?.hasLid == true ? OnOff.text(settings.awakeWithLidClosed) : nil
        case .sendNotifications: OnOff.text(settings.sendsNotifications)
        case .removeFiles: settings.removesFiles.rawValue.dashed
        case .homeNetwork: OnOff.text(settings.listensOnHomeNetwork)
        case .vpn: OnOff.text(settings.listensOnVPN)
        case .mcpAccess: settings.mcpAccess.rawValue.dashed
        case .colorsAndFont: snapshot.colorsAndFont?.rawValue.dashed
        }
    }

    private static func value(of setting: PortalSetting, _ settings: PortalSettings) -> String? {
        switch setting {
        case .newSession: settings.newSession ?? SentPortalSettings.asksEveryTime
        case .notifyNeedsInput: OnOff.text(settings.notifiesWhenASessionNeedsInput)
        case .notifyDone: OnOff.text(settings.notifiesWhenASessionIsDone)
        case .showHavenName: OnOff.text(settings.namesTheHaven)
        case .lock: OnOff.text(settings.locksPortal)
        case .textSize: settings.textSize.map { $0 == $0.rounded() ? String(Int($0)) : String($0) }
        case .crashReports: OnOff.text(settings.sendsCrashReports)
        }
    }

    func change(_ name: String, to value: String) async throws {
        if let setting = HavenSetting(rawValue: name) {
            try await change(setting, to: value)
            return
        }
        guard let setting = PortalSetting(rawValue: name) else {
            throw CommandFailure("There is no setting \(name). Run `haven settings` to see them.")
        }
        guard link.place.isThisMac else {
            throw CommandFailure("Portal keeps this setting for this Mac. Change it without a Haven.")
        }
        try await change(setting, to: value)
    }

    private func change(_ setting: HavenSetting, to value: String) async throws {
        guard link.place.isThisMac || setting.canChangeFromADifferentMac else {
            throw CommandFailure("The setting \(setting.rawValue) can only be changed on the Mac of that Haven.")
        }
        let connection = link.connection
        switch setting {
        case .name:
            try await connection.renameHaven(to: value)
        case .keepMacAwake:
            // Version 0.3.0 of the tool took only "on" and "off".
            let time = try OnOff.value(value).map { $0 ? .whileBusy : .never } ?? Self.choice(value, for: name(setting)) as AwakeTime
            try await connection.changeSettings(to: SentSettings(awakeTime: time))
        case .keepAwakeWithLidClosed:
            guard let awake = link.snapshot.awake else {
                throw CommandFailure("That Haven is too old for this setting. Update it first.")
            }
            guard awake.hasLid else {
                throw CommandFailure("That Mac has no lid.")
            }
            try await connection.changeSettings(to: SentSettings(awakeWithLidClosed: Self.isOn(value, for: name(setting))))
        case .sendNotifications:
            try await connection.changeSettings(to: SentSettings(sendsNotifications: Self.isOn(value, for: name(setting))))
        case .homeNetwork:
            try await connection.changeSettings(to: SentSettings(listensOnHomeNetwork: Self.isOn(value, for: name(setting))))
        case .vpn:
            try await connection.changeSettings(to: SentSettings(listensOnVPN: Self.isOn(value, for: name(setting))))
        case .removeFiles:
            try await connection.changeSettings(to: SentSettings(removesFiles: Self.choice(value, for: name(setting))))
        case .mcpAccess:
            try await connection.changeSettings(to: SentSettings(mcpAccess: Self.choice(value, for: name(setting))))
        case .colorsAndFont:
            // A Haven of before this setting closes the connection at the request.
            guard link.snapshot.colorsAndFont != nil else {
                throw CommandFailure("That Haven is too old for this setting. Update it first.")
            }
            try await connection.changeColorsAndFont(to: Self.choice(value, for: name(setting)))
        }
    }

    private func change(_ setting: PortalSetting, to value: String) async throws {
        var sent = SentPortalSettings()
        switch setting {
        case .newSession: sent.newSession = value
        case .notifyNeedsInput: sent.notifiesWhenASessionNeedsInput = try Self.isOn(value, for: setting.rawValue)
        case .notifyDone: sent.notifiesWhenASessionIsDone = try Self.isOn(value, for: setting.rawValue)
        case .showHavenName: sent.namesTheHaven = try Self.isOn(value, for: setting.rawValue)
        case .lock: sent.locksPortal = try Self.isOn(value, for: setting.rawValue)
        case .crashReports: sent.sendsCrashReports = try Self.isOn(value, for: setting.rawValue)
        case .textSize:
            let sizes = SentPortalSettings.textSizes
            guard let size = Double(value), sizes.contains(size) else {
                throw CommandFailure("The setting \(setting.rawValue) takes a number from \(Int(sizes.lowerBound)) to \(Int(sizes.upperBound)).")
            }
            sent.textSize = size
        }
        let socket = paths.portalSocket
        try await onAThread { [sent] in try PortalSocket.change(sent, at: socket) }
    }

    private func name(_ setting: HavenSetting) -> String {
        setting.rawValue
    }

    private static func isOn(_ value: String, for name: String) throws -> Bool {
        guard let isOn = OnOff.value(value) else {
            throw CommandFailure("The setting \(name) takes on or off.")
        }
        return isOn
    }

    private static func choice<Choice: RawRepresentable & CaseIterable>(_ value: String, for name: String) throws -> Choice where Choice.RawValue == String {
        guard let choice = Choice.allCases.first(where: { $0.rawValue.dashed == value.dashed.lowercased() }) else {
            throw CommandFailure("The setting \(name) takes one of these: \(Choice.allCases.map(\.rawValue.dashed).joined(separator: ", ")).")
        }
        return choice
    }
}
