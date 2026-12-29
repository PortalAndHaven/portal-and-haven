import CloudKit
import HavenClient
import HavenCore
import HavenLink
import Observation
import UIKit
import UserNotifications

// What iOS says about the notifications of Portal on this iPhone.
enum NotificationPermission: Equatable {
    // iOS did not ask the user yet.
    case notAsked
    case allowed
    // The user said no, or turned the notifications off in the settings of iOS.
    case refused
}

// The notifications of Portal on this iPhone: the question of iOS, the two switches of the
// settings, and the tap on a notification.
//
// Haven writes a small note to the iCloud of the user when a session needs input or is done.
// iCloud keeps a subscription for each kind of note that the user wants, and Apple sends the
// notification. A subscription counts for the iCloud account. So the two switches count for
// each device of the user that has Portal, and each device shows what the account has.
@Observable
final class PhoneNotifications {
    static let shared = PhoneNotifications()

    enum Problem: Equatable {
        // This iPhone is not signed in to iCloud.
        case noAccount
        // iCloud did not change a switch.
        case notReached
    }

    private(set) var permission = NotificationPermission.notAsked
    // The subscriptions of the account at the last look.
    private var wishesOfTheAccount: NoteWishes
    private var namesTheHavenOnThisIPhone: Bool {
        didSet {
            if usesTheSystem {
                NoteDeviceSettings.setNamesTheHaven(namesTheHavenOnThisIPhone, in: Self.deviceSettings)
            }
        }
    }
    private var problemOfICloud: Problem?

    private struct Switches {
        var wishes: NoteWishes
        var namesTheHaven: Bool
    }

    // The three switches during the demo. They start as the ones of the user. A change stays in
    // memory, because a subscription counts for each device of the user.
    private var switchesOfTheDemo: Switches?

    // What the two switches show.
    var wishes: NoteWishes {
        switchesOfTheDemo?.wishes ?? wishesOfTheAccount
    }
    // The third switch: a notification starts its second line with the name of the Haven. This
    // one counts for this iPhone only. The notification extension reads it from the settings
    // that it shares with the app.
    var namesTheHaven: Bool {
        get {
            switchesOfTheDemo?.namesTheHaven ?? namesTheHavenOnThisIPhone
        }
        set {
            guard switchesOfTheDemo == nil else {
                switchesOfTheDemo?.namesTheHaven = newValue
                return
            }
            namesTheHavenOnThisIPhone = newValue
        }
    }
    // The demo asks iCloud nothing, so it has no problem with it.
    var problem: Problem? {
        switchesOfTheDemo == nil ? problemOfICloud : nil
    }
    // The kind whose switch waits for the answer of iCloud.
    private(set) var changing: SessionNote.Kind?
    // The session of a notification that the user tapped. The list of sessions opens it.
    var openRequest: SessionRoute?

    @ObservationIgnored private let subscriber: NoteSubscriber
    // False for the sample states of a debug build. Portal then asks iOS and iCloud nothing.
    @ObservationIgnored private let usesTheSystem: Bool
    // The sessions that the user can see now: one for each window that shows one. Two windows of the
    // iPad can show the same session.
    @ObservationIgnored private var shownSessions: [SessionRoute] = []
    @ObservationIgnored private var asksTheUser = false

    // A build with no shared settings keeps the choice in the settings of the app. Such a build
    // has no iCloud, so it gets no notification that could show the name.
    private static var deviceSettings: UserDefaults {
        NoteDeviceSettings.shared() ?? .standard
    }

    private init() {
        let memory = DefaultsNoteWishMemory()
        #if DEBUG
        if let sample = DebugLaunch.sampleNotifications {
            usesTheSystem = false
            wishesOfTheAccount = .standard
            namesTheHavenOnThisIPhone = false
            subscriber = NoteSubscriber(store: SampleNoteSubscriptions(fails: sample.failsAChange), memory: SampleNoteWishMemory())
            permission = sample.permission
            problemOfICloud = sample.problem
            return
        }
        #endif
        usesTheSystem = true
        wishesOfTheAccount = memory.load().wishes ?? .standard
        namesTheHavenOnThisIPhone = NoteDeviceSettings.namesTheHaven(in: Self.deviceSettings)
        let store: any NoteSubscriptionStore = CloudNoteSubscriptions.appCanUseICloud ? CloudNoteSubscriptions() : NoNoteSubscriptions()
        subscriber = NoteSubscriber(store: store, memory: memory)
    }

    // MARK: - The question of iOS and the subscriptions

    // At each move of Portal to the front and after a pairing. Portal asks for notifications
    // when this iPhone has a Haven, so the user knows what they are for.
    func refresh(havens: Int) {
        guard usesTheSystem else {
            return
        }
        #if DEBUG
        // The sample Haven of a debug build is no pairing. So it gives no question of iOS, which
        // would lie over the screen that a look check or a tap test needs.
        guard DebugLaunch.sampleHaven == nil else {
            return
        }
        #endif
        Task {
            await readPermission(asksWith: havens > 0)
            if permission == .allowed {
                await look()
            }
        }
    }

    private func readPermission(asksWith canAsk: Bool) async {
        let center = UNUserNotificationCenter.current()
        var current = Self.permission(for: await center.notificationSettings().authorizationStatus)
        if current == .notAsked, canAsk, !asksTheUser {
            asksTheUser = true
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            asksTheUser = false
            // The request can come back with a no while the question of iOS is still on the
            // screen. So the settings of iOS say what the user answered.
            current = Self.permission(for: await center.notificationSettings().authorizationStatus)
        }
        if current != permission {
            permission = current
        }
    }

    private static func permission(for status: UNAuthorizationStatus) -> NotificationPermission {
        switch status {
        case .notDetermined: .notAsked
        case .denied: .refused
        default: .allowed
        }
    }

    // Reads the subscriptions of the account. A look that fails leaves the switches as they are.
    // Portal comes to the front often, for example after each question of iOS. So a new look
    // waits until the last look that worked is some time ago.
    private func look() async {
        do {
            guard let found = try await subscriber.lookIfDue() else {
                return
            }
            // A switch that changes now shows its new position until iCloud answers. That
            // answer has the two switches.
            if changing == nil {
                wishesOfTheAccount = found
            }
            if problemOfICloud == .noAccount {
                problemOfICloud = nil
            }
        } catch NoteStoreError.noAccount {
            problemOfICloud = .noAccount
        } catch {
            // The next move to the front looks again.
        }
    }

    // A switch of the settings. The switch shows the new position while iCloud works. It goes
    // back when iCloud did not do the change.
    func set(_ kind: SessionNote.Kind, to isWanted: Bool) {
        guard switchesOfTheDemo == nil else {
            switchesOfTheDemo?.wishes[kind] = isWanted
            return
        }
        guard changing == nil, wishesOfTheAccount[kind] != isWanted else {
            return
        }
        let before = wishesOfTheAccount
        wishesOfTheAccount[kind] = isWanted
        changing = kind
        problemOfICloud = nil
        Task {
            do {
                wishesOfTheAccount = try await subscriber.set(kind, to: isWanted)
            } catch NoteStoreError.noAccount {
                wishesOfTheAccount = await knownWishes(or: before)
                problemOfICloud = .noAccount
            } catch {
                wishesOfTheAccount = await knownWishes(or: before)
                problemOfICloud = .notReached
            }
            changing = nil
        }
    }

    func startTheDemo() {
        switchesOfTheDemo = Switches(wishes: wishesOfTheAccount, namesTheHaven: namesTheHavenOnThisIPhone)
    }

    func endTheDemo() {
        switchesOfTheDemo = nil
    }

    // The switches after a change that iCloud did not do. A look that ended during that change
    // did not reach the switches. They take its result here.
    private func knownWishes(or before: NoteWishes) async -> NoteWishes {
        await subscriber.knownWishes ?? before
    }

    // MARK: - A notification

    nonisolated static func note(in userInfo: [AnyHashable: Any]) -> SessionNote? {
        let found = CKNotification(fromRemoteNotificationDictionary: userInfo) as? CKQueryNotification
        return SessionNote(recordFields: found?.recordFields) ?? SessionNote(notification: userInfo)
    }

    // The user tapped the notification of this note.
    func open(_ note: SessionNote) {
        openRequest = SessionRoute(haven: note.haven.id, session: note.session)
    }

    // A note for the session on the screen needs no banner: the user sees that session.
    func isOnTheScreen(_ note: SessionNote) -> Bool {
        #if DEBUG
        DebugLog.write("notification of \(note.session.rawValue), on the screen: \(shownSessions.map(\.session.rawValue))")
        #endif
        return shownSessions.contains(SessionRoute(haven: note.haven.id, session: note.session))
    }

    // The screen of a session opened, or its window came back to the front. The notifications of the
    // session leave the list of iOS.
    func sessionOpened(_ route: SessionRoute) {
        shownSessions.append(route)
        guard usesTheSystem else {
            return
        }
        removeTheNotifications(of: route)
    }

    private func removeTheNotifications(of route: SessionRoute) {
        Task {
            let center = UNUserNotificationCenter.current()
            let ofThisSession = await center.deliveredNotifications().filter { delivered in
                Self.note(in: delivered.request.content.userInfo).map { $0.haven.id == route.haven && $0.session == route.session } ?? false
            }
            center.removeDeliveredNotifications(withIdentifiers: ofThisSession.map(\.request.identifier))
        }
    }

    // The user cannot see the session anymore in one of the windows.
    func sessionClosed(_ route: SessionRoute) {
        if let index = shownSessions.firstIndex(of: route) {
            shownSessions.remove(at: index)
        }
    }
}

// iOS gives the app delegate the notifications: the one that arrives while Portal is in front,
// and the one that the user tapped.
extension PhoneAppDelegate: UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Apple sends the notifications of iCloud only to an app that asked for remote
        // notifications. This call asks the user nothing.
        application.registerForRemoteNotifications()
        if ThisDevice.isAnIPad {
            _ = PadKeyboard.shared
        }
        return true
    }

    // The two methods below take the completion handler of iOS and call it on the main actor.
    // The `async` forms call it on a different thread, and UIKit then stops the app after a tap
    // on a notification. See `SystemHandler`.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let note = PhoneNotifications.note(in: notification.request.content.userInfo)
        let done = SystemHandler(completionHandler)
        Task { @MainActor in
            let isOnTheScreen = note.map { PhoneNotifications.shared.isOnTheScreen($0) } ?? false
            done.call(isOnTheScreen ? [] : [.banner, .list, .sound])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let note = PhoneNotifications.note(in: response.notification.request.content.userInfo)
        let done = SystemHandler(completionHandler)
        Task { @MainActor in
            if let note {
                PhoneNotifications.shared.open(note)
            }
            done.call()
        }
    }
}

#if DEBUG
// The sample states of the launch argument --sample-notifications. The switches then work with
// a list in memory.
enum SampleNotifications: String {
    case allowed
    case refused
    case notAsked = "not-asked"
    case noAccount = "no-account"
    case notReached = "not-reached"

    var permission: NotificationPermission {
        switch self {
        case .refused: .refused
        case .notAsked: .notAsked
        case .allowed, .noAccount, .notReached: .allowed
        }
    }

    var problem: PhoneNotifications.Problem? {
        self == .noAccount ? .noAccount : nil
    }

    var failsAChange: Bool {
        self == .notReached
    }
}

private actor SampleNoteSubscriptions: NoteSubscriptionStore {
    nonisolated struct NotReached: Error {}

    private let fails: Bool
    private var kinds = NoteWishes.standard.kinds

    init(fails: Bool) {
        self.fails = fails
    }

    func subscribedKinds() async throws -> Set<SessionNote.Kind> {
        kinds
    }

    func subscribe(to kind: SessionNote.Kind) async throws {
        try await answerAsICloud()
        kinds.insert(kind)
    }

    func unsubscribe(from kind: SessionNote.Kind) async throws {
        try await answerAsICloud()
        kinds.remove(kind)
    }

    func subscribeToSleepWarnings() async throws {}

    private func answerAsICloud() async throws {
        try? await Task.sleep(for: .milliseconds(400))
        if fails {
            throw NotReached()
        }
    }
}

private nonisolated struct SampleNoteWishMemory: NoteWishMemory {
    func load() -> NoteWishRecord {
        NoteWishRecord(wishes: .standard, isSetUp: true)
    }

    func save(_ record: NoteWishRecord) {}
}
#endif
