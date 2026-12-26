import Foundation
import HavenCore

// One notification for the devices of the user. Haven keeps it as a small record in the private
// iCloud database of the user. Apple then sends a notification to each device with Portal.
//
// A note has names only: the Haven, the session and the project. It never has the text of a
// question or a text of the screen of a session.
public struct SessionNote: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        // The session waits for the user.
        case needsInput = "needs_input"
        // The tool of the session ended its answer.
        case done
    }

    // A new id for each note. A session can get a second note while the first one is not gone
    // from iCloud yet.
    public var id: UUID
    public var haven: HavenInfo
    public var session: SessionID
    // Nil for a session with no name, and for a plain terminal whose name is the title of its
    // program. The notification then shows the name of the program, as a list does for a
    // session with no name.
    public var sessionName: String?
    // The name of the program of the session, such as "Claude Code". Nil from a Haven of before
    // this field.
    public var program: String?
    // The name of the project of the session.
    public var project: String
    public var kind: Kind
    // When Haven made the note.
    public var time: Date

    public init(id: UUID = UUID(), haven: HavenInfo, session: SessionID, sessionName: String?, program: String? = nil, project: String, kind: Kind, time: Date) {
        self.id = id
        self.haven = haven
        self.session = session
        self.sessionName = sessionName
        self.program = program
        self.project = project
        self.kind = kind
        self.time = time
    }
}

// The text of the notification on a device. The notification extension of Portal makes it from
// the note. Haven puts `shownName` in the record too, for the text that iCloud itself makes when
// the extension did not run.
extension SessionNote {
    // What a list shows as the name of the session.
    public var shownName: String {
        sessionName ?? program ?? "A session"
    }

    public var title: String {
        switch kind {
        case .needsInput: "\(shownName) needs you"
        case .done: "\(shownName) is done"
        }
    }

    // The second line: the project and the state, with the words that a list uses for the state.
    // It starts with the name of the Haven when the user turned that on in the settings of
    // Portal. iOS shows the title on one line and cuts a long one. This line can use more lines,
    // so the name of the Haven is here and not in the title.
    public func detail(namesTheHaven: Bool) -> String {
        let parts = [namesTheHaven ? haven.name : "", project, kind.stateLabel]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension SessionNote.Kind {
    public var stateLabel: String {
        switch self {
        case .needsInput: "Input required"
        case .done: "Done"
        }
    }
}

// The note as one text. The record in iCloud keeps this text in one field, and Apple sends that
// field with the notification. So the app that shows the notification gets the complete note
// with no second request to iCloud.
extension SessionNote {
    public var payload: String? {
        NotePayload.text(of: self)
    }

    public init?(payload: String) {
        guard let note = NotePayload.value(Self.self, of: payload) else {
            return nil
        }
        self = note
    }
}

enum NotePayload {
    static func text(of value: some Encodable) -> String? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func value<Value: Decodable>(_ type: Value.Type, of text: String) -> Value? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try? decoder.decode(type, from: Data(text.utf8))
    }

    static func value<Value: Decodable>(_ type: Value.Type, recordFields: [String: Any]?) -> Value? {
        (recordFields?[NoteCloud.payloadField] as? String).flatMap { value(type, of: $0) }
    }

    // The content of a notification of iCloud, as iOS gives it to the app: the part `ck` has the
    // part `qry` for a record that a subscription found, and `af` holds the fields.
    static func recordFields(notification userInfo: [AnyHashable: Any]) -> [String: Any]? {
        let cloud = userInfo["ck"] as? [String: Any]
        let found = cloud?["qry"] as? [String: Any]
        return found?["af"] as? [String: Any]
    }
}

// Where the notes are in iCloud. Haven writes there, and Portal has its subscriptions there.
public enum NoteCloud {
    public static let container = "iCloud.nl.roodfruit.haven"
    public static let recordType = "SessionNote"
    // The field of the record that holds the complete note. A subscription of Portal asks
    // iCloud to send this field with the notification.
    public static let payloadField = "payload"
}

// What the user chose for the notifications on this device. On the iPhone, Portal writes it to
// the settings that the app and its notification extension share. The extension has no key of
// a Haven and opens no connection, so this is all that it has of Portal.
public enum NoteDeviceSettings {
    // The key in the Info.plist of the app and of the extension that names the shared place.
    private static let groupKey = "PortalAppGroup"
    private static let namesTheHavenKey = "notificationsNameTheHaven"

    // Nil in a build whose Info.plist names no shared place.
    public static func shared(for bundle: Bundle = .main) -> UserDefaults? {
        guard let group = bundle.object(forInfoDictionaryKey: groupKey) as? String, !group.isEmpty else {
            return nil
        }
        return UserDefaults(suiteName: group)
    }

    // True when the user wants the name of the Haven in each notification. The user decides
    // this, and the number of Havens does not. A user who never chose gets no name: most
    // users have one Haven.
    public static func namesTheHaven(in settings: UserDefaults?) -> Bool {
        settings?.bool(forKey: namesTheHavenKey) ?? false
    }

    public static func setNamesTheHaven(_ namesTheHaven: Bool, in settings: UserDefaults?) {
        settings?.set(namesTheHaven, forKey: namesTheHavenKey)
    }
}

// A notification that Apple sends for a new record has the fields that the subscription asked
// for. Portal and its notification extension read the note from them.
extension SessionNote {
    public init?(recordFields: [String: Any]?) {
        guard let note = NotePayload.value(Self.self, recordFields: recordFields) else {
            return nil
        }
        self = note
    }

    public init?(notification userInfo: [AnyHashable: Any]) {
        self.init(recordFields: NotePayload.recordFields(notification: userInfo))
    }
}

extension SessionNote.Kind {
    // The name of the subscription in iCloud for this kind of note. iCloud keeps a subscription
    // for the account of the user. So each device of that account uses the same two names.
    public var subscriptionID: String {
        "session-notes-\(rawValue)"
    }

    // The kind of note for what a session does now. Nil for a session that gets no note.
    public init?(_ activity: SessionActivity?) {
        switch activity {
        case .needsInput: self = .needsInput
        case .done: self = .done
        case .working, nil: return nil
        }
    }
}
