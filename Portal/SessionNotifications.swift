import AppKit
import HavenClient
import HavenCore
import HavenLink
import Observation
import UserNotifications

// The notifications that Portal for the Mac shows itself: a session of the Haven on this Mac
// needs the user or is done. They do not go through iCloud. Portal has a connection to that
// Haven while it runs, so it sees each change of a session itself. `SessionAlertDesk` has the
// rule for a notification.
//
// Portal for the Mac has no settings window yet. Until it has one, the user turns the
// notifications of Portal on and off in the settings of macOS.
final class SessionNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SessionNotifications()

    // The settings window will show these two values as switches. A user without a value gets
    // the standard of the designs: a notification for "needs input" and none for "done".
    private nonisolated enum Setting {
        static let needsInput = "notifiesWhenASessionNeedsInput"
        static let done = "notifiesWhenASessionIsDone"
    }

    // What a notification keeps about its session. The name of a notification is `nameStart`
    // and the id of its session, so a new one replaces the one before it.
    private nonisolated enum Field {
        static let session = "session"
        static let kind = "kind"
        static let nameStart = "session-"
    }

    private var model: PortalModel?
    private var desk = SessionAlertDesk()
    // False until Portal read the notifications that an earlier run left in the list of macOS.
    private var knowsTheEarlierRun = false
    private var askedTheUser = false
    private var wakeUp: Task<Void, Never>?

    private var center: UNUserNotificationCenter {
        UNUserNotificationCenter.current()
    }

    // Portal calls this one time, at its start. A click on a notification can start Portal. So
    // macOS must find the delegate before the start ends.
    func follow(_ model: PortalModel) {
        self.model = model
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
            desk.adopt(Self.sessions(of: await center.deliveredNotifications()))
            knowsTheEarlierRun = true
            watch()
            look()
        }
    }

    // Looks again after each change of the sessions, of the chosen session and of the window.
    private func watch() {
        guard let model else {
            return
        }
        withObservationTracking {
            _ = model.snapshot
            _ = model.selection
            _ = model.hasWindow
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.look()
                self?.watch()
            }
        }
    }

    private func look() {
        guard knowsTheEarlierRun, let model, model.snapshot.isLoaded else {
            return
        }
        #if DEBUG
        // The sample sessions of a look check are of no Haven.
        guard !SampleSessions.isOn else {
            return
        }
        #endif
        askTheUserOnce()

        var kinds: [SessionID: SessionNote.Kind] = [:]
        for session in model.snapshot.sessions where !session.isEnded {
            kinds[session.id] = SessionNote.Kind(session.activity)
        }
        let actions = desk.follow(kinds: kinds, load: model.snapshot.loadCount, lookedAt: sessionOnTheScreen, wanted: wishes.kinds, now: .now)
        for action in actions {
            switch action {
            case .show(let session, let kind): show(session, kind)
            case .takeBack(let session): takeBack(session)
            }
        }
        waitForTheNextDeadline()
    }

    private func waitForTheNextDeadline() {
        wakeUp?.cancel()
        wakeUp = nil
        guard let deadline = desk.nextDeadline else {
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

    // The session that the user looks at now. A window of Portal behind a different app does
    // not count: the user can be at work in that app.
    private var sessionOnTheScreen: SessionID? {
        guard let model, model.hasWindow, NSApplication.shared.isActive else {
            return nil
        }
        let window = NSApplication.shared.windows.first { $0.identifier?.rawValue == PortalApp.mainWindow }
        guard let window, window.isVisible, !window.isMiniaturized else {
            return nil
        }
        return model.selection
    }

    private var wishes: NoteWishes {
        let settings = UserDefaults.standard
        return NoteWishes(
            needsInput: settings.object(forKey: Setting.needsInput) as? Bool ?? NoteWishes.standard.needsInput,
            done: settings.object(forKey: Setting.done) as? Bool ?? NoteWishes.standard.done
        )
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

    private func show(_ id: SessionID, _ kind: SessionNote.Kind) {
        guard let model, let session = model.snapshot.session(id), let haven = model.snapshot.haven else {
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
        add(note, hasSound: !DebugLaunch.notificationsAreSilent)
        #else
        add(note, hasSound: true)
        #endif
    }

    // The text is the text of a notification on the iPhone, from the same code. A new
    // notification of a session replaces the one before it. Without the permission of the
    // user, macOS shows nothing.
    private func add(_ note: SessionNote, hasSound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = note.title
        content.body = note.detail(namesTheHaven: NoteDeviceSettings.namesTheHaven(in: .standard))
        content.sound = hasSound ? .default : nil
        content.userInfo = [Field.session: note.session.rawValue, Field.kind: note.kind.rawValue]
        center.add(UNNotificationRequest(identifier: Self.identifier(of: note.session), content: content, trigger: nil))
    }

    private func takeBack(_ session: SessionID) {
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier(of: session)])
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier(of: session)])
    }

    private nonisolated static func identifier(of session: SessionID) -> String {
        Field.nameStart + session.rawValue
    }

    private nonisolated static func session(of content: UNNotificationContent) -> SessionID? {
        (content.userInfo[Field.session] as? String).flatMap(SessionID.init)
    }

    private static func sessions(of delivered: [UNNotification]) -> [SessionID: SessionNote.Kind] {
        var sessions: [SessionID: SessionNote.Kind] = [:]
        for notification in delivered {
            let content = notification.request.content
            guard let id = session(of: content), let kind = (content.userInfo[Field.kind] as? String).flatMap(SessionNote.Kind.init) else {
                continue
            }
            sessions[id] = kind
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
        add(note, hasSound: false)
    }
    #endif
}
