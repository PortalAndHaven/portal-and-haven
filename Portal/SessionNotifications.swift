import AppKit
import HavenClient
import HavenCore
import HavenLink
import Observation
import UserNotifications

// The notifications that Portal for the Mac shows itself: a session of a Haven of this Mac needs
// the user or is done. They do not go through iCloud. Portal has a connection to each Haven
// while it runs, so it sees each change of a session itself. This holds for the Haven on this
// Mac and for each paired Haven on a different Mac. `SessionAlertDesk` has the rule for a
// notification, with one desk for each Haven. The settings window has the switches for the kinds
// of notification. See `MacSettings`.
final class SessionNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SessionNotifications()

    // What a notification keeps about its session. The name of a notification is `nameStart`
    // and the id of its session, so a new one replaces the one before it. A notification of a
    // Haven on a different Mac also has the key of that Haven in its name.
    private nonisolated enum Field {
        static let session = "session"
        static let kind = "kind"
        static let haven = "haven"
        static let nameStart = "session-"
    }

    private var mac: MacModel?
    private var desks: [HavenSlot: SessionAlertDesk] = [:]
    // The notifications that an earlier run left in the list of macOS, for the desk of each Haven.
    // A notification of before the Havens on a different Mac has no Haven: it is of this Mac.
    private var earlier: [HavenSlot: [SessionID: SessionNote.Kind]] = [:]
    // False until Portal read the notifications that an earlier run left in the list of macOS.
    private var knowsTheEarlierRun = false
    // The Havens whose Mac goes to sleep with its lid closed.
    private var macsThatSleep: Set<HavenSlot> = []
    private var askedTheUser = false
    private var wakeUp: Task<Void, Never>?

    private var center: UNUserNotificationCenter {
        UNUserNotificationCenter.current()
    }

    // Portal calls this one time, at its start. A click on a notification can start Portal. So
    // macOS must find the delegate before the start ends.
    func follow(_ mac: MacModel) {
        self.mac = mac
        center.delegate = self

        // The user looks at a session only while Portal is in front with its window on the
        // screen. So each of these changes can change what the user looks at.
        let changes = [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didResignActiveNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
        ]
        for change in changes {
            NotificationCenter.default.addObserver(forName: change, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.look()
                }
            }
        }

        Task {
            earlier = Self.sessions(of: await center.deliveredNotifications())
            knowsTheEarlierRun = true
            watch()
            look()
        }
    }

    // Looks again after each change of the Havens, of their sessions, of the chosen session and
    // of the window.
    private func watch() {
        guard let mac else {
            return
        }
        withObservationTracking {
            _ = mac.active
            _ = mac.screen
            _ = mac.lock.isLocked
            for slot in mac.slots {
                let portal = mac.portal(slot)
                _ = portal?.snapshot
                _ = portal?.selection
                _ = portal?.hasWindow
            }
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.look()
                self?.watch()
            }
        }
    }

    private func look() {
        guard knowsTheEarlierRun, let mac else {
            return
        }
        #if DEBUG
        // The sample sessions of a look check are of no Haven.
        guard !SampleSessions.isOn else {
            return
        }
        #endif
        // The Haven of a different person gives no notification on this Mac.
        for slot in mac.ownSlots {
            guard let portal = mac.portal(slot), portal.snapshot.isLoaded else {
                continue
            }
            askTheUserOnce()

            var kinds: [SessionID: SessionNote.Kind] = [:]
            for session in portal.snapshot.sessions where !session.isEnded {
                kinds[session.id] = SessionNote.Kind(session.activity)
            }
            var desk = desks[slot] ?? newDesk(for: slot)
            let actions = desk.follow(kinds: kinds, load: portal.snapshot.loadCount, lookedAt: sessionOnTheScreen(of: slot), wanted: MacSettings.shared.wishes.kinds, now: .now)
            desks[slot] = desk
            for action in actions {
                switch action {
                case .show(let session, let kind): show(session, kind, of: slot)
                case .takeBack(let session): takeBack(session, of: slot)
                }
            }
            warnWhenTheMacSleeps(portal.snapshot, of: slot)
        }
        waitForTheNextDeadline()
    }

    // Nobody looks at the screen of this Mac when it goes to sleep with its lid closed. So the
    // warning is only for a Haven on a different Mac.
    private func warnWhenTheMacSleeps(_ snapshot: HavenSnapshot, of slot: HavenSlot) {
        guard slot != .thisMac, let haven = snapshot.haven else {
            return
        }
        guard snapshot.awake?.goesToSleep == true, let limit = snapshot.awake?.limit else {
            if macsThatSleep.remove(slot) != nil {
                center.removeDeliveredNotifications(withIdentifiers: [Self.sleepIdentifier(of: slot)])
            }
            return
        }
        guard macsThatSleep.insert(slot).inserted else {
            return
        }
        #if DEBUG
        add(SleepWarning(haven: haven, limit: limit, time: .now), of: slot, hasSound: !DebugLaunch.notificationsAreSilent)
        #else
        add(SleepWarning(haven: haven, limit: limit, time: .now), of: slot, hasSound: true)
        #endif
    }

    private func add(_ warning: SleepWarning, of slot: HavenSlot, hasSound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = SleepWarning.title
        content.body = warning.text
        content.sound = hasSound ? .default : nil
        center.add(UNNotificationRequest(identifier: Self.sleepIdentifier(of: slot), content: content, trigger: nil))
    }

    private nonisolated static func sleepIdentifier(of slot: HavenSlot) -> String {
        "sleep-" + slot.key
    }

    private func newDesk(for slot: HavenSlot) -> SessionAlertDesk {
        var desk = SessionAlertDesk()
        desk.adopt(earlier.removeValue(forKey: slot) ?? [:])
        return desk
    }

    private func waitForTheNextDeadline() {
        wakeUp?.cancel()
        wakeUp = nil
        guard let deadline = desks.values.compactMap(\.nextDeadline).min() else {
            return
        }
        wakeUp = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled else {
                return
            }
            self?.look()
        }
    }

    // The session of this Haven that the user looks at now. A window of Portal behind a different
    // app does not count: the user can be at work in that app. A locked Portal shows no session.
    private func sessionOnTheScreen(of slot: HavenSlot) -> SessionID? {
        guard let mac, !mac.lock.isLocked, mac.active == slot, mac.screen == .sessions, let portal = mac.portal(slot), portal.hasWindow, NSApplication.shared.isActive else {
            return nil
        }
        let window = NSApplication.shared.windows.first { $0.identifier?.rawValue == PortalApp.mainWindow }
        guard let window, window.isVisible, !window.isMiniaturized else {
            return nil
        }
        return portal.selection
    }

    // macOS shows its question one time. Portal asks when it knows the sessions of a Haven, so
    // the user knows what the notifications are for.
    private func askTheUserOnce() {
        guard !askedTheUser else {
            return
        }
        askedTheUser = true
        Task {
            guard await center.notificationSettings().authorizationStatus == .notDetermined else {
                return
            }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    // MARK: - A notification

    private func show(_ id: SessionID, _ kind: SessionNote.Kind, of slot: HavenSlot) {
        guard let model = mac?.portal(slot), let session = model.snapshot.session(id), let haven = model.snapshot.haven else {
            return
        }
        let note = SessionNote(
            haven: haven,
            session: id,
            sessionName: session.nameInANotification,
            program: session.programName,
            project: model.projectName(of: session),
            kind: kind,
            time: .now
        )
        #if DEBUG
        add(note, of: slot, hasSound: !DebugLaunch.notificationsAreSilent)
        #else
        add(note, of: slot, hasSound: true)
        #endif
    }

    // The text is the text of a notification on the iPhone, from the same code. A new
    // notification of a session replaces the one before it. Without the permission of the
    // user, macOS shows nothing.
    private func add(_ note: SessionNote, of slot: HavenSlot, hasSound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = note.title
        content.body = note.detail(namesTheHaven: MacSettings.shared.namesTheHaven)
        content.sound = hasSound ? .default : nil
        content.userInfo = [Field.session: note.session.rawValue, Field.kind: note.kind.rawValue, Field.haven: slot.key]
        center.add(UNNotificationRequest(identifier: Self.identifier(of: note.session, in: slot), content: content, trigger: nil))
    }

    private func takeBack(_ session: SessionID, of slot: HavenSlot) {
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier(of: session, in: slot)])
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier(of: session, in: slot)])
    }

    // A notification of this Mac keeps the name of before the Havens on a different Mac. So
    // Portal still finds a notification that an older build left.
    private nonisolated static func identifier(of session: SessionID, in slot: HavenSlot) -> String {
        slot == .thisMac ? Field.nameStart + session.rawValue : Field.nameStart + slot.key + "-" + session.rawValue
    }

    private nonisolated static func session(of content: UNNotificationContent) -> SessionID? {
        (content.userInfo[Field.session] as? String).flatMap(SessionID.init)
    }

    private static func sessions(of delivered: [UNNotification]) -> [HavenSlot: [SessionID: SessionNote.Kind]] {
        var sessions: [HavenSlot: [SessionID: SessionNote.Kind]] = [:]
        for notification in delivered {
            let content = notification.request.content
            guard let id = session(of: content), let kind = (content.userInfo[Field.kind] as? String).flatMap(SessionNote.Kind.init) else {
                continue
            }
            let slot = (content.userInfo[Field.haven] as? String).flatMap(HavenSlot.init(key:)) ?? .thisMac
            sessions[slot, default: [:]][id] = kind
        }
        return sessions
    }

    // MARK: - What macOS asks

    // The two methods below take the completion handler of macOS and call it on the main actor.
    // The `async` forms call it on a different thread. See `SystemHandler`.
    //
    // macOS asks this for a notification that comes while Portal is in front. The rule gives no
    // notification for the session that the user looks at. So each one that comes here is for a
    // different session, and it shows.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let hasSound = notification.request.content.sound != nil
        let done = SystemHandler(completionHandler)
        Task { @MainActor in
            done.call(hasSound ? [.banner, .list, .sound] : [.banner, .list])
        }
    }

    // A click brings Portal to the front at the session. The link to a session does this: it
    // also opens the window when Portal runs without it, and it works before the sessions of
    // Haven arrived.
    //
    // The link goes to this copy of Portal by its place on the disk. A Mac can have a second
    // copy of Portal, and macOS can start that copy for a link with no place.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let isAClick = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        let session = Self.session(of: response.notification.request.content)
        let done = SystemHandler(completionHandler)
        Task { @MainActor in
            if isAClick, let session {
                let link = PortalLink.session(session).url()
                NSWorkspace.shared.open([link], withApplicationAt: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
            }
            done.call()
        }
    }

    #if DEBUG
    // The launch argument --sample-notification shows one notification with the texts of the
    // designs and with no sound. It asks macOS nothing. So it shows only when the user allowed
    // the notifications of Portal before.
    func showSample(_ sample: DebugLaunch.SampleNotification, in model: PortalModel) {
        if let limit = sample.limit {
            add(SleepWarning(haven: HavenInfo(id: UUID(), name: "MacBook Pro"), limit: limit, time: .now), of: .thisMac, hasSound: false)
            return
        }
        let ofTheDesign = model.snapshot.sessions.first { $0.name == sample.sessionOfTheDesign }
        let note = SessionNote(
            haven: model.snapshot.haven ?? SampleSessions.haven,
            session: ofTheDesign?.id ?? SessionID("samp2e33")!,
            sessionName: sample.hasAName ? sample.sessionOfTheDesign : nil,
            program: "Claude Code",
            project: "Acme Booking API",
            kind: sample.kind,
            time: .now
        )
        add(note, of: .thisMac, hasSound: false)
    }
    #endif
}
