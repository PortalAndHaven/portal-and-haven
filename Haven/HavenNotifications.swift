import AppKit
import HavenCore
import HavenLink
import Observation
import UserNotifications

// The notifications that Haven itself shows on this Mac: a device wants to pair, the VPN on this Mac
// is off, and Haven blocked a device that a different program added. The notifications for a session are
// a different thing. They go through iCloud to the devices of the user, and Portal shows them.
@Observable
final class HavenNotifications: NSObject, UNUserNotificationCenterDelegate {
    enum Permission {
        // macOS did not ask the user yet.
        case notAsked
        case allowed
        // The user said no. Only the user can change that, in System Settings.
        case refused
    }

    private nonisolated enum Kind: String {
        case pairing
        case vpnOff = "vpn-off"
        case deviceBlocked = "device-blocked"
    }

    private(set) var permission = Permission.notAsked
    // What a click on the notification about the VPN does.
    @ObservationIgnored var openVPNSettings: () -> Void = {}
    // What a click on the notification about a blocked device does.
    @ObservationIgnored var showDevices: () -> Void = {}

    private var center: UNUserNotificationCenter {
        UNUserNotificationCenter.current()
    }

    func start() {
        center.delegate = self
        Task { await refresh() }
    }

    // The user can change the permission in System Settings while Haven runs.
    func refresh() async {
        #if DEBUG
        if let sample = DebugLaunch.sampleNotificationPermission {
            permission = sample
            return
        }
        #endif
        let current: Permission = switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: .allowed
        case .denied: .refused
        default: .notAsked
        }
        if current != permission {
            permission = current
        }
    }

    // macOS shows its question one time. After a "no" this does nothing.
    func ask() async {
        #if DEBUG
        guard DebugLaunch.sampleNotificationPermission == nil else {
            return
        }
        #endif
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        await refresh()
    }

    func openSettings() {
        guard let link = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(HavenIdentifiers.haven)") else {
            return
        }
        NSWorkspace.shared.open(link)
    }

    // MARK: - The notifications

    // The window "Add a device" shows the same title. The user can be in a different app at
    // the moment that the device asks.
    func tellThatADeviceWantsToPair(name: String, kind: DeviceKind) {
        show(.pairing, title: "\(name) wants to pair with this Mac", text: "If this \(kind.title) is yours, you can confirm it in Haven.")
    }

    func tellThatAPersonWantsToLook(name: String) {
        show(.pairing, title: "\(name) wants to look", text: "If you're sharing a session with them, you can confirm it in Haven.")
    }

    func takeBackThePairingNotice() {
        takeBack(.pairing)
    }

    // The title and the first sentence of the box in the menu bar panel. macOS cuts a long text
    // of a notification, and a click on this one opens the VPN settings.
    func tellThatTheVPNIsOff(devicesReachTheHomeNetwork: Bool) {
        show(
            .vpnOff,
            title: "The VPN on this Mac is off",
            text: devicesReachTheHomeNetwork
                ? "Right now, your devices can only reach this Mac on your home network."
                : "Your devices can't reach this Mac right now."
        )
    }

    func takeBackTheVPNNotice() {
        takeBack(.vpnOff)
    }

    // The tab "Devices" of the settings has the complete text.
    func tellThatADeviceWasBlocked(name: String) {
        show(.deviceBlocked, title: "A device was blocked", text: "Another program on this Mac tried to add \"\(name)\". It can't open your sessions.")
    }

    // A new notification of a kind replaces the one before it. Without the permission of the
    // user, macOS shows nothing.
    private func show(_ kind: Kind, title: String, text: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = text
        #if DEBUG
        content.sound = DebugLaunch.notificationsAreSilent ? nil : .default
        #else
        content.sound = .default
        #endif
        center.add(UNNotificationRequest(identifier: kind.rawValue, content: content, trigger: nil))
    }

    private func takeBack(_ kind: Kind) {
        center.removeDeliveredNotifications(withIdentifiers: [kind.rawValue])
        center.removePendingNotificationRequests(withIdentifiers: [kind.rawValue])
    }

    // MARK: - A click on a notification

    // The window "Add a device" is open while a device waits. So Haven only comes to the front.
    //
    // The method takes the completion handler of macOS and calls it on the main actor. The
    // `async` form calls it on a different thread. See `SystemHandler`.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let kind = Kind(rawValue: response.notification.request.identifier)
        let done = SystemHandler(completionHandler)
        Task { @MainActor in
            switch kind {
            case .pairing: NSApplication.shared.activate()
            case .vpnOff: openVPNSettings()
            case .deviceBlocked: showDevices()
            case nil: break
            }
            done.call()
        }
    }
}
