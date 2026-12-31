import Foundation
import HavenCore
import HavenLink

// The messages between a client and the daemon. Portal, the Haven app and the haven tool use them,
// so they are public. They use the frame of the keeper messages, with JSON as the content.
//
// A new message type and a new optional part of a message do not change the version. A client and
// a daemon of different versions refuse each other. Portal on a device then needs a new build.
//
// A client opens one control connection that starts with `hello`. For each session that it shows,
// it opens one more connection that starts with `open session`. After `session opened`, the daemon
// passes each byte on to the keeper of the session and back. Then the keeper messages apply.
public enum LinkMessage: Equatable, Sendable {
    // From a client.
    case hello(LinkHello)
    case watch
    case addProject(AddProject)
    case renameProject(RenameProject)
    case removeProject(RemoveProject)
    case startSession(StartSession)
    case endSession(EndSession)
    case renameSession(RenameSession)
    case allowNameChange(AllowNameChange)
    case memoryRequest(MemoryRequest)
    case openSession(OpenSession)
    case appearanceRequest(AppearanceRequest)
    case folderRequest(FolderRequest)
    case closeSession(CloseSession)
    case programCheck(ProgramCheck)
    case renameHaven(RenameHaven)
    case settingsRequest(SettingsRequest)
    case changeSettings(ChangeSettings)
    case accessRequest(AccessRequest)
    case startPairing(StartPairing)
    case confirmPairing(ConfirmPairing)
    case cancelPairing(CancelPairing)
    case removeDevice(RemoveDevice)
    case checkNetworks(CheckNetworks)
    case changeLocalPortal(ChangeLocalPortal)
    case report(SessionReport)
    case continueSession(ContinueSession)
    case saveTemplate(SaveTemplate)
    case removeTemplate(RemoveTemplate)
    case orderTemplates(OrderTemplates)
    // The answer of the Haven app to `note request`. It is the only answer that a client sends.
    case noteAnswer(NoteAnswer)
    case addGroup(AddGroup)
    case renameGroup(RenameGroup)
    case removeGroup(RemoveGroup)
    case moveSession(MoveSession)
    case changeColorsAndFont(ChangeColorsAndFont)
    case moveGroup(MoveGroup)
    // Only to a Haven whose `welcome` says that it takes files.
    case storeFile(StoreFile)
    // Only to a Haven whose `welcome` says that it gives files.
    case readFile(ReadFile)
    // Only to a Haven whose `welcome` says that it orders projects.
    case orderProjects(OrderProjects)
    // These three only to a Haven whose `welcome` says that it shares sessions.
    case shareSession(ShareSession)
    case stopSharing(StopSharing)
    case shareWithSomebodyNew(ShareWithSomebodyNew)
    // Only to a Haven whose `welcome` says that it knows unwatched windows.
    case unwatchedWindows(UnwatchedWindows)
    // Only as the answer to the message `check number value of Haven`.
    case checkNumberValueOfPortal(CheckNumberValue)

    // From the haven tool to Portal for the Mac, on the socket of Portal. See `PortalServer`.
    case havensRequest(HavensRequest)
    case openHaven(OpenHaven)
    case portalSettingsRequest(PortalSettingsRequest)
    case changePortalSettings(ChangePortalSettings)

    // From the daemon.
    case welcome(LinkWelcome)
    case refused(LinkRefusal)
    case state(LinkState)
    case projectChanged(Project)
    case sessionChanged(SessionSummary)
    case removed(LinkRemoval)
    case done(LinkDone)
    case failed(LinkFailure)
    case memory(LinkMemory)
    case sessionOpened
    case appearance(LinkAppearance)
    case folders(LinkFolders)
    case programChecked(LinkProgramCheck)
    case havenChanged(HavenInfo)
    case settings(LinkSettings)
    case access(LinkAccess)
    case pairing(LinkPairing)
    case pairingChanged(PairingChange)
    case deviceChanged(Device)
    case networksChanged([HavenNetwork])
    case localPortalChanged(LocalPortal)
    // Only for a client whose `hello` said that it follows the templates.
    case templatesChanged(TemplateList)
    // Only for a client whose `hello` said that it writes notes.
    case noteRequest(NoteRequest)
    // Only for a client whose `hello` said that it follows the setting "Colors and font".
    case colorsAndFontChanged(ColorsAndFontChange)
    // Only as the answer to `read file`.
    case filePiece(LinkFilePiece)
    // Only for a client whose `hello` said that it follows the settings.
    case settingsChanged(HavenSettings)
    // Only for a Haven app whose `hello` said that it shows a pairing of the haven tool.
    case pairingStarted(LinkPairing)
    // Only for a client whose `hello` said that it follows how the Mac stays awake.
    case awakeChanged(AwakeState)
    // Only for a client whose `hello` said that it follows the order of the projects.
    case projectOrderChanged(ProjectOrderChange)
    // Only for a client of the user whose `hello` said that it knows sharing. It has everything that
    // the user shares.
    case sharingChanged(Sharing)
    // Only for a new device whose `hello` has the commitment to its own value.
    case checkNumberValueOfHaven(CheckNumberValue)

    // From Portal for the Mac to the haven tool.
    case havens(LinkHavens)
    case havenOpened
    case portalSettings(LinkPortalSettings)
}

public extension LinkMessage {
    // The number of a request, for an answer that refuses a request of any kind. Nil for a message
    // without a number.
    var requestNumber: Int? {
        struct Numbered: Decodable {
            var request: Int
        }
        let payload = LinkFrame.encode(self).dropFirst(WireFrame.headerLength)
        return try? JSONDecoder().decode(Numbered.self, from: Data(payload)).request
    }
}

public enum LinkProtocol {
    public static let version: UInt16 = 4
}

// The keeper messages use the types below 128. So a keeper message on the socket of the daemon,
// or the reverse, is a message of an unknown type.
enum LinkType: UInt8 {
    case hello = 128
    case watch = 129
    case addProject = 130
    case renameProject = 131
    case removeProject = 132
    case startSession = 133
    case endSession = 134
    case renameSession = 135
    case allowNameChange = 136
    case memoryRequest = 137
    case openSession = 138
    case appearanceRequest = 139
    case folderRequest = 140
    case closeSession = 141
    case programCheck = 142
    case renameHaven = 143
    case settingsRequest = 144
    case changeSettings = 145
    case accessRequest = 146
    case startPairing = 147
    case confirmPairing = 148
    case cancelPairing = 149
    case removeDevice = 150
    case checkNetworks = 151
    case changeLocalPortal = 152
    case report = 153
    case continueSession = 154
    case saveTemplate = 155
    case removeTemplate = 156
    case orderTemplates = 157
    case noteAnswer = 158
    case addGroup = 159
    case renameGroup = 160
    case removeGroup = 161
    case moveSession = 162
    case changeColorsAndFont = 163
    case moveGroup = 164
    case storeFile = 165
    case readFile = 166
    case havensRequest = 167
    case openHaven = 168
    case portalSettingsRequest = 169
    case changePortalSettings = 170
    case orderProjects = 171
    case shareSession = 172
    case stopSharing = 173
    case shareWithSomebodyNew = 174
    case unwatchedWindows = 175
    case checkNumberValueOfPortal = 176

    case welcome = 192
    case refused = 193
    case state = 194
    case projectChanged = 195
    case sessionChanged = 196
    case removed = 197
    case done = 198
    case failed = 199
    case memory = 200
    case sessionOpened = 201
    case appearance = 202
    case folders = 203
    case programChecked = 204
    case havenChanged = 205
    case settings = 206
    case access = 207
    case pairing = 208
    case pairingChanged = 209
    case deviceChanged = 210
    case networksChanged = 211
    case localPortalChanged = 212
    case templatesChanged = 213
    case noteRequest = 214
    case colorsAndFontChanged = 215
    case filePiece = 216
    case settingsChanged = 217
    case pairingStarted = 218
    case havens = 219
    case havenOpened = 220
    case portalSettings = 221
    case awakeChanged = 222
    case projectOrderChanged = 223
    case sharingChanged = 224
    case checkNumberValueOfHaven = 225
}

public enum LinkFrame {
    public static func encode(_ message: LinkMessage) -> [UInt8] {
        switch message {
        case .hello(let hello): frame(.hello, hello)
        case .watch: WireFrame.frame(type: LinkType.watch.rawValue, [])
        case .addProject(let request): frame(.addProject, request)
        case .renameProject(let request): frame(.renameProject, request)
        case .removeProject(let request): frame(.removeProject, request)
        case .startSession(let request): frame(.startSession, request)
        case .endSession(let request): frame(.endSession, request)
        case .renameSession(let request): frame(.renameSession, request)
        case .allowNameChange(let request): frame(.allowNameChange, request)
        case .memoryRequest(let request): frame(.memoryRequest, request)
        case .openSession(let request): frame(.openSession, request)
        case .appearanceRequest(let request): frame(.appearanceRequest, request)
        case .folderRequest(let request): frame(.folderRequest, request)
        case .closeSession(let request): frame(.closeSession, request)
        case .programCheck(let request): frame(.programCheck, request)
        case .renameHaven(let request): frame(.renameHaven, request)
        case .settingsRequest(let request): frame(.settingsRequest, request)
        case .changeSettings(let request): frame(.changeSettings, request)
        case .accessRequest(let request): frame(.accessRequest, request)
        case .startPairing(let request): frame(.startPairing, request)
        case .confirmPairing(let request): frame(.confirmPairing, request)
        case .cancelPairing(let request): frame(.cancelPairing, request)
        case .removeDevice(let request): frame(.removeDevice, request)
        case .checkNetworks(let request): frame(.checkNetworks, request)
        case .changeLocalPortal(let request): frame(.changeLocalPortal, request)
        case .report(let report): frame(.report, report)
        case .continueSession(let request): frame(.continueSession, request)
        case .saveTemplate(let request): frame(.saveTemplate, request)
        case .removeTemplate(let request): frame(.removeTemplate, request)
        case .orderTemplates(let request): frame(.orderTemplates, request)
        case .noteAnswer(let answer): frame(.noteAnswer, answer)
        case .addGroup(let request): frame(.addGroup, request)
        case .renameGroup(let request): frame(.renameGroup, request)
        case .removeGroup(let request): frame(.removeGroup, request)
        case .moveSession(let request): frame(.moveSession, request)
        case .changeColorsAndFont(let request): frame(.changeColorsAndFont, request)
        case .moveGroup(let request): frame(.moveGroup, request)
        case .storeFile(let request): frame(.storeFile, request)
        case .readFile(let request): frame(.readFile, request)
        case .orderProjects(let request): frame(.orderProjects, request)
        case .shareSession(let request): frame(.shareSession, request)
        case .stopSharing(let request): frame(.stopSharing, request)
        case .shareWithSomebodyNew(let request): frame(.shareWithSomebodyNew, request)
        case .unwatchedWindows(let windows): frame(.unwatchedWindows, windows)
        case .checkNumberValueOfPortal(let value): frame(.checkNumberValueOfPortal, value)
        case .havensRequest(let request): frame(.havensRequest, request)
        case .openHaven(let request): frame(.openHaven, request)
        case .portalSettingsRequest(let request): frame(.portalSettingsRequest, request)
        case .changePortalSettings(let request): frame(.changePortalSettings, request)
        case .welcome(let welcome): frame(.welcome, welcome)
        case .refused(let refusal): frame(.refused, refusal)
        case .state(let state): frame(.state, state)
        case .projectChanged(let project): frame(.projectChanged, project)
        case .sessionChanged(let session): frame(.sessionChanged, session)
        case .removed(let removal): frame(.removed, removal)
        case .done(let done): frame(.done, done)
        case .failed(let failure): frame(.failed, failure)
        case .memory(let memory): frame(.memory, memory)
        case .sessionOpened: WireFrame.frame(type: LinkType.sessionOpened.rawValue, [])
        case .appearance(let appearance): frame(.appearance, appearance)
        case .folders(let folders): frame(.folders, folders)
        case .programChecked(let check): frame(.programChecked, check)
        case .havenChanged(let haven): frame(.havenChanged, haven)
        case .settings(let settings): frame(.settings, settings)
        case .access(let access): frame(.access, access)
        case .pairing(let pairing): frame(.pairing, pairing)
        case .pairingChanged(let change): frame(.pairingChanged, change)
        case .deviceChanged(let device): frame(.deviceChanged, device)
        case .networksChanged(let networks): frame(.networksChanged, networks)
        case .localPortalChanged(let portal): frame(.localPortalChanged, portal)
        case .templatesChanged(let templates): frame(.templatesChanged, templates)
        case .noteRequest(let request): frame(.noteRequest, request)
        case .colorsAndFontChanged(let change): frame(.colorsAndFontChanged, change)
        case .filePiece(let piece): frame(.filePiece, piece)
        case .settingsChanged(let settings): frame(.settingsChanged, settings)
        case .pairingStarted(let pairing): frame(.pairingStarted, pairing)
        case .awakeChanged(let state): frame(.awakeChanged, state)
        case .projectOrderChanged(let change): frame(.projectOrderChanged, change)
        case .sharingChanged(let sharing): frame(.sharingChanged, sharing)
        case .checkNumberValueOfHaven(let value): frame(.checkNumberValueOfHaven, value)
        case .havens(let havens): frame(.havens, havens)
        case .havenOpened: WireFrame.frame(type: LinkType.havenOpened.rawValue, [])
        case .portalSettings(let settings): frame(.portalSettings, settings)
        }
    }

    static func decode(type: UInt8, payload: [UInt8]) throws -> LinkMessage {
        guard let known = LinkType(rawValue: type) else {
            throw WireError.unknownType(type)
        }

        switch known {
        case .hello: return .hello(try WireFrame.value(type, payload))
        case .watch: return .watch
        case .addProject: return .addProject(try WireFrame.value(type, payload))
        case .renameProject: return .renameProject(try WireFrame.value(type, payload))
        case .removeProject: return .removeProject(try WireFrame.value(type, payload))
        case .startSession: return .startSession(try WireFrame.value(type, payload))
        case .endSession: return .endSession(try WireFrame.value(type, payload))
        case .renameSession: return .renameSession(try WireFrame.value(type, payload))
        case .allowNameChange: return .allowNameChange(try WireFrame.value(type, payload))
        case .memoryRequest: return .memoryRequest(try WireFrame.value(type, payload))
        case .openSession: return .openSession(try WireFrame.value(type, payload))
        case .appearanceRequest: return .appearanceRequest(try WireFrame.value(type, payload))
        case .folderRequest: return .folderRequest(try WireFrame.value(type, payload))
        case .closeSession: return .closeSession(try WireFrame.value(type, payload))
        case .programCheck: return .programCheck(try WireFrame.value(type, payload))
        case .renameHaven: return .renameHaven(try WireFrame.value(type, payload))
        case .settingsRequest: return .settingsRequest(try WireFrame.value(type, payload))
        case .changeSettings: return .changeSettings(try WireFrame.value(type, payload))
        case .accessRequest: return .accessRequest(try WireFrame.value(type, payload))
        case .startPairing: return .startPairing(try WireFrame.value(type, payload))
        case .confirmPairing: return .confirmPairing(try WireFrame.value(type, payload))
        case .cancelPairing: return .cancelPairing(try WireFrame.value(type, payload))
        case .removeDevice: return .removeDevice(try WireFrame.value(type, payload))
        case .checkNetworks: return .checkNetworks(try WireFrame.value(type, payload))
        case .changeLocalPortal: return .changeLocalPortal(try WireFrame.value(type, payload))
        case .report: return .report(try WireFrame.value(type, payload))
        case .continueSession: return .continueSession(try WireFrame.value(type, payload))
        case .saveTemplate: return .saveTemplate(try WireFrame.value(type, payload))
        case .removeTemplate: return .removeTemplate(try WireFrame.value(type, payload))
        case .orderTemplates: return .orderTemplates(try WireFrame.value(type, payload))
        case .noteAnswer: return .noteAnswer(try WireFrame.value(type, payload))
        case .addGroup: return .addGroup(try WireFrame.value(type, payload))
        case .renameGroup: return .renameGroup(try WireFrame.value(type, payload))
        case .removeGroup: return .removeGroup(try WireFrame.value(type, payload))
        case .moveSession: return .moveSession(try WireFrame.value(type, payload))
        case .changeColorsAndFont: return .changeColorsAndFont(try WireFrame.value(type, payload))
        case .moveGroup: return .moveGroup(try WireFrame.value(type, payload))
        case .storeFile: return .storeFile(try WireFrame.value(type, payload))
        case .readFile: return .readFile(try WireFrame.value(type, payload))
        case .orderProjects: return .orderProjects(try WireFrame.value(type, payload))
        case .shareSession: return .shareSession(try WireFrame.value(type, payload))
        case .stopSharing: return .stopSharing(try WireFrame.value(type, payload))
        case .shareWithSomebodyNew: return .shareWithSomebodyNew(try WireFrame.value(type, payload))
        case .unwatchedWindows: return .unwatchedWindows(try WireFrame.value(type, payload))
        case .checkNumberValueOfPortal: return .checkNumberValueOfPortal(try WireFrame.value(type, payload))
        case .havensRequest: return .havensRequest(try WireFrame.value(type, payload))
        case .openHaven: return .openHaven(try WireFrame.value(type, payload))
        case .portalSettingsRequest: return .portalSettingsRequest(try WireFrame.value(type, payload))
        case .changePortalSettings: return .changePortalSettings(try WireFrame.value(type, payload))
        case .welcome: return .welcome(try WireFrame.value(type, payload))
        case .refused: return .refused(try WireFrame.value(type, payload))
        case .state: return .state(try WireFrame.value(type, payload))
        case .projectChanged: return .projectChanged(try WireFrame.value(type, payload))
        case .sessionChanged: return .sessionChanged(try WireFrame.value(type, payload))
        case .removed: return .removed(try WireFrame.value(type, payload))
        case .done: return .done(try WireFrame.value(type, payload))
        case .failed: return .failed(try WireFrame.value(type, payload))
        case .memory: return .memory(try WireFrame.value(type, payload))
        case .sessionOpened: return .sessionOpened
        case .appearance: return .appearance(try WireFrame.value(type, payload))
        case .folders: return .folders(try WireFrame.value(type, payload))
        case .programChecked: return .programChecked(try WireFrame.value(type, payload))
        case .havenChanged: return .havenChanged(try WireFrame.value(type, payload))
        case .settings: return .settings(try WireFrame.value(type, payload))
        case .access: return .access(try WireFrame.value(type, payload))
        case .pairing: return .pairing(try WireFrame.value(type, payload))
        case .pairingChanged: return .pairingChanged(try WireFrame.value(type, payload))
        case .deviceChanged: return .deviceChanged(try WireFrame.value(type, payload))
        case .networksChanged: return .networksChanged(try WireFrame.value(type, payload))
        case .localPortalChanged: return .localPortalChanged(try WireFrame.value(type, payload))
        case .templatesChanged: return .templatesChanged(try WireFrame.value(type, payload))
        case .noteRequest: return .noteRequest(try WireFrame.value(type, payload))
        case .colorsAndFontChanged: return .colorsAndFontChanged(try WireFrame.value(type, payload))
        case .filePiece: return .filePiece(try WireFrame.value(type, payload))
        case .settingsChanged: return .settingsChanged(try WireFrame.value(type, payload))
        case .pairingStarted: return .pairingStarted(try WireFrame.value(type, payload))
        case .awakeChanged: return .awakeChanged(try WireFrame.value(type, payload))
        case .projectOrderChanged: return .projectOrderChanged(try WireFrame.value(type, payload))
        case .sharingChanged: return .sharingChanged(try WireFrame.value(type, payload))
        case .checkNumberValueOfHaven: return .checkNumberValueOfHaven(try WireFrame.value(type, payload))
        case .havens: return .havens(try WireFrame.value(type, payload))
        case .havenOpened: return .havenOpened
        case .portalSettings: return .portalSettings(try WireFrame.value(type, payload))
        }
    }

    private static func frame<Value: Encodable>(_ type: LinkType, _ value: Value) -> [UInt8] {
        WireFrame.frame(type: type.rawValue, WireFrame.json(value))
    }
}

public struct LinkDecoder: MessageDecoder {
    private var frames = FrameReader()

    package var maximumPayload: Int {
        get { frames.maximumPayload }
        set { frames.maximumPayload = newValue }
    }

    public init() {}

    public mutating func append(_ bytes: UnsafeRawBufferPointer) {
        frames.append(bytes)
    }

    public mutating func append(_ bytes: [UInt8]) {
        frames.append(bytes)
    }

    public mutating func next() throws -> LinkMessage? {
        guard let frame = try frames.next() else {
            return nil
        }
        return try LinkFrame.decode(type: frame.type, payload: frame.payload)
    }

    // The bytes after the last complete message. After `open session` they belong to the keeper.
    package mutating func takeRest() -> [UInt8] {
        frames.takeRest()
    }
}
