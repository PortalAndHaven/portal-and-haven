import CloudKit
import HavenCore
import HavenLink
import UserNotifications

// iOS starts this extension for each notification of a note, also while Portal is closed and the
// iPhone is locked. It makes the text of the notification from the note. It has no key of a Haven
// and it opens no connection: it reads only the note, and what the user chose about the name of
// the Haven in a notification.
//
// When this extension cannot read the note, iOS shows the text that iCloud made from the record.
final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        if let warning = Self.sleepWarning(in: request.content.userInfo) {
            content.title = SleepWarning.title
            content.body = warning.text
            content.threadIdentifier = "\(warning.haven.id.uuidString)-sleep"
            // The user must see it now: a Mac that sleeps cannot send a second one.
            content.interruptionLevel = .timeSensitive
            contentHandler(content)
            return
        }
        guard let note = Self.note(in: request.content.userInfo) else {
            contentHandler(request.content)
            return
        }

        content.title = note.title
        content.body = note.detail(namesTheHaven: NoteDeviceSettings.namesTheHaven(in: NoteDeviceSettings.shared()))
        // iOS puts the notifications of one session together.
        content.threadIdentifier = "\(note.haven.id.uuidString)-\(note.session.rawValue)"
        contentHandler(content)
    }

    // The reader of CloudKit knows the content that Apple sends. The second reader takes the
    // fields from the same content by their names.
    static func note(in userInfo: [AnyHashable: Any]) -> SessionNote? {
        SessionNote(recordFields: recordFields(in: userInfo)) ?? SessionNote(notification: userInfo)
    }

    static func sleepWarning(in userInfo: [AnyHashable: Any]) -> SleepWarning? {
        SleepWarning(recordFields: recordFields(in: userInfo)) ?? SleepWarning(notification: userInfo)
    }

    private static func recordFields(in userInfo: [AnyHashable: Any]) -> [String: Any]? {
        (CKNotification(fromRemoteNotificationDictionary: userInfo) as? CKQueryNotification)?.recordFields
    }
}
