import AppKit
import HavenClient
import HavenCore
import HavenLink
import HavenWire
import Observation
import SwiftUI

// One Haven in Portal for the Mac: the Haven on this Mac, or a Haven on a different Mac that this
// Mac is paired with.
nonisolated enum HavenSlot: Hashable, Sendable {
    case thisMac
    case paired(UUID)

    // The name in the settings of the app.
    var key: String {
        switch self {
        case .thisMac: "this-mac"
        case .paired(let id): id.uuidString
        }
    }

    init?(key: String) {
        if key == "this-mac" {
            self = .thisMac
            return
        }
        guard let id = UUID(uuidString: key) else {
            return nil
        }
        self = .paired(id)
    }
}

// What the right side of the window shows.
enum MacScreen: Equatable {
    case overview
    case sessions
    case havens
}

// A sheet of the main window. Each Haven has its own sheets in its `PortalModel`. The window
// shows one sheet at a time.
enum WindowSheet: Identifiable {
    case ofAHaven(HavenSlot, PortalSheet)
    case addAHaven
    case removeHaven(UUID)
    case removeDevice(RemovedDevice)

    var id: String {
        switch self {
        case .ofAHaven(let slot, let sheet): "\(slot.key)-\(sheet.id)"
        case .addAHaven: "add-a-haven"
        case .removeHaven(let id): "remove-haven-\(id)"
        case .removeDevice(let removed): "remove-device-\(removed.slot.key)-\(removed.device.id)"
        }
    }
}

// A row of the sidebar that shows its name as a field.
struct RenamedRow: Equatable {
    let slot: HavenSlot
    let row: RowWithAName
}

// The state of Portal for the Mac: the Haven on this Mac through its local socket, each paired
// Haven through the network, the Haven of the chosen session, and the open sheet.
@Observable
final class MacModel {
    private static let activeKey = "activeHaven"
    private static let collapsedKey = "collapsedHavens"
    private static let orderKey = "orderOfTheHavens"
    private static let hadAHavenKey = "hadAHavenOnThisMac"
    // The drawings of Portal for the Mac say "Trying again every 2 seconds" for a Haven on a
    // different Mac too.
    static let retryDelay: TimeInterval = 2

    let local: PortalModel
    let paired: PairedHavens

    // The Haven of the session that the window shows.
    private(set) var active: HavenSlot {
        didSet {
            UserDefaults.standard.set(active.key, forKey: Self.activeKey)
        }
    }
    // Portal opens on the Overview, as in the designs. Each click and each key that opens a screen
    // or a session sets this value, also the same value again. The selection of more sessions
    // goes away with it.
    var screen = MacScreen.overview {
        didSet {
            clearTheSelection()
        }
    }
    // The text in the search field of the sidebar. The search changes only the sidebar.
    var searchText = ""
    // The Haven that the screen "Havens" shows.
    var chosenOnTheHavensScreen = HavenSlot.thisMac
    // The Havens that show no projects in the sidebar. Only a sidebar with more than one Haven has
    // a row for each Haven.
    var collapsedHavens: Set<HavenSlot> {
        didSet {
            UserDefaults.standard.set(collapsedHavens.map(\.key), forKey: Self.collapsedKey)
        }
    }
    // Empty until the user moves a Haven. Each device keeps its own order, because one Haven does
    // not know the others.
    private var orderOfTheHavens: [HavenSlot] {
        didSet {
            UserDefaults.standard.set(orderOfTheHavens.map(\.key), forKey: Self.orderKey)
        }
    }
    var addsAHaven = false
    // The question "Remove ... from Portal?".
    var removesHaven: UUID?
    // The question "Remove ... from ...?" for a device of a Haven.
    var removesDevice: RemovedDevice?
    // The Haven of the window "Templates".
    var templatesHaven = HavenSlot.thisMac
    // The row that shows its name as a field. One row at a time.
    private(set) var renamedRow: RenamedRow?
    // The sessions that the user selected in the sidebar with Command or Shift, see
    // SidebarSelection.swift.
    var selected = SessionSelection<HavenSlot>()
    // One more for each click that selected a session. The sidebar then takes the keyboard.
    var selectionClicks = 0
    // The modifier keys of the last press of the mouse button.
    @ObservationIgnored var modifiersOfTheClick: NSEvent.ModifierFlags = []
    // What the user drags in the sidebar.
    private(set) var drag: SidebarDrag?
    // The search in the shown session.
    let find = SessionFind()
    let lock = MacLock(settings: .shared)
    // The rule for the screen "Connect Portal to your Mac". The fact that the Haven on this Mac
    // answered one time stays for each later start.
    private var firstStart: FirstStart {
        didSet {
            if firstStart.hadAHaven, !oldValue.hadAHaven {
                UserDefaults.standard.set(true, forKey: Self.hadAHavenKey)
            }
        }
    }
    // True while "Connect to Haven on this Mac" tries. A second click then does nothing.
    @ObservationIgnored private var connectsToTheLocalHaven = false

    init(local: PortalModel) {
        self.local = local
        firstStart = FirstStart(hadAHaven: Self.hadAHaven(local))
        paired = PairedHavens(
            device: .mac,
            retryDelay: Self.retryDelay,
            deviceName: { Host.current().localizedName ?? ProcessInfo.processInfo.hostName },
            texts: PairedHavens.DeviceTexts(
                keychainFailed: "Something went wrong while pairing. Try again.",
                noOneConfirmed: "Something went wrong while pairing. Try again."
            )
        )
        active = UserDefaults.standard.string(forKey: Self.activeKey).flatMap(HavenSlot.init(key:)) ?? .thisMac
        collapsedHavens = Set((UserDefaults.standard.stringArray(forKey: Self.collapsedKey) ?? []).compactMap(HavenSlot.init(key:)))
        orderOfTheHavens = (UserDefaults.standard.stringArray(forKey: Self.orderKey) ?? []).compactMap(HavenSlot.init(key:))
        paired.onForget = { [weak self] id in
            self?.forgot(id)
        }
        paired.onPaired = {
            MacSettings.shared.pairedWithANewHaven()
        }
        local.onStatus = { [weak self] status in
            self?.firstStart.took(status)
        }
        lock.atEachLock {
            LinkOpener.closeTheQuestion()
        }
        MacSettings.shared.checkTheLock(for: paired.havens.map(\.id))
        lock.lockAtTheStart()
        // Portal for the Mac is in use while it runs.
        paired.setInUse(true)
        #if DEBUG
        DebugLaunch.addTheSampleHaven(to: paired)
        SampleSessions.addTheSharedHaven(to: paired)
        #endif
        if portal(active) == nil {
            active = .thisMac
        }
    }

    // MARK: - The first start

    // The window shows "Connect Portal to your Mac" in place of the sidebar and the sessions.
    var showsTheFirstStart: Bool {
        firstStart.shows(pairedHavens: paired.havens.count)
    }

    // A Portal of before this screen stored no such fact. The file with the settings of the
    // terminal comes from the Haven on this Mac, so it shows an earlier connection.
    private static func hadAHaven(_ local: PortalModel) -> Bool {
        #if DEBUG
        if DebugLaunch.showsTheFirstStart {
            return false
        }
        #endif
        if UserDefaults.standard.bool(forKey: hadAHavenKey) {
            return true
        }
        guard local.engineConfig != nil else {
            return false
        }
        UserDefaults.standard.set(true, forKey: hadAHavenKey)
        return true
    }

    // "Connect to Haven on this Mac". Portal tries each few seconds by itself, and the screen
    // goes away when Haven answers. This try is at once, and it tells the user when no Haven
    // answers.
    func connectToTheHavenOnThisMac() {
        guard !connectsToTheLocalHaven else {
            return
        }
        connectsToTheLocalHaven = true
        Task {
            let status = await local.connection.tryNow()
            connectsToTheLocalHaven = false
            if case .offline = status {
                local.problem = HavenConnection.notRunning
            }
        }
    }

    // MARK: - The Havens

    // The Havens of Portal. A Mac without a Haven of its own can have only Havens of different persons, who
    // share a session. Then this Mac is no Haven, so no list says that it is offline.
    var slots: [HavenSlot] {
        let others = everySlot.filter { $0 != .thisMac }
        let hasAHavenHere = firstStart.hadAHaven || local.isConnected || local.refusal != nil
        guard !hasAHavenHere, !others.isEmpty, others.allSatisfy({ portal($0)?.onlyLooks == true }) else {
            return everySlot
        }
        return others
    }

    // Each Haven with a model. The sheets and the problems of the window use the model of the Haven on this
    // Mac, also on a Mac without one.
    //
    // The order that the user made with a drag. A Haven that is not in it comes after the others:
    // the Haven on this Mac first, then the paired Havens in the order of their pairing. A Mac that
    // is paired with its own Haven shows that Haven one time.
    private var everySlot: [HavenSlot] {
        #if DEBUG
        if SampleSessions.isOn, DebugLaunch.sampleHaven == nil, SampleSessions.sharedHaven == nil {
            return [.thisMac]
        }
        #endif
        let ownID = local.haven?.id
        let others = paired.havens
            .filter { $0.id != ownID && paired.portals[$0.id] != nil }
            .map { HavenSlot.paired($0.id) }
        return ([.thisMac] + others).inOrder(of: orderOfTheHavens, by: \.self)
    }

    // What the sidebar and Overview show. The screen "Havens" shows each Haven.
    var listed: ListedHavens<HavenSlot> {
        ListedHavens(slots.compactMap { slot in portal(slot)?.listed(as: slot) })
    }

    var hasMoreHavens: Bool {
        listed.hasMoreHavens
    }

    func portal(_ slot: HavenSlot) -> PortalModel? {
        switch slot {
        case .thisMac: local
        case .paired(let id): paired.portals[id]
        }
    }

    var activePortal: PortalModel {
        portal(active) ?? local
    }

    func slot(of portal: PortalModel) -> HavenSlot? {
        everySlot.first { self.portal($0) === portal }
    }

    func pairedHaven(_ slot: HavenSlot) -> PairedHaven? {
        guard case .paired(let id) = slot else {
            return nil
        }
        return paired.havens.first { $0.id == id }
    }

    func name(of slot: HavenSlot) -> String {
        if let haven = pairedHaven(slot) {
            return portal(slot)?.haven?.name ?? haven.name
        }
        return local.havenName
    }

    // A Haven of a different person has the icon of a shared session: see `PairedHaven.icon`.
    func icon(of slot: HavenSlot) -> ImageResource {
        guard portal(slot)?.onlyLooks != true else {
            return .users
        }
        return (pairedHaven(slot)?.macKind ?? portal(slot)?.snapshot.macKind).icon
    }

    // "New session" and "Add project" start on the Haven of the chosen session. When that Haven
    // is offline, a Haven with a connection is a better start. A Haven of a different person takes
    // neither of the two.
    var slotForANewSession: HavenSlot {
        if activePortal.takesChanges {
            return active
        }
        return slots.first { portal($0)?.takesChanges == true } ?? ownSlots.first { $0 == active } ?? .thisMac
    }

    var anyHavenTakesChanges: Bool {
        slots.contains { portal($0)?.takesChanges == true }
    }

    // Without the Havens of a different person, who only shares sessions with this user.
    var ownSlots: [HavenSlot] {
        listed.own
    }

    // True when the user must choose the Haven for a new session or a new project.
    var hasMoreOwnHavens: Bool {
        ownSlots.count > 1
    }

    // Nil when more than one Haven shares nothing. The text then says "somebody".
    var nameOfTheHavenThatSharesNothing: String? {
        let sharingNothing = listed.sharingNothing
        return sharingNothing.count == 1 ? name(of: sharingNothing[0]) : nil
    }

    // "Add project" of the menu bar.
    func openUnlessLocked(_ sheet: PortalSheet) {
        guard !lock.isLocked else {
            return
        }
        portal(slotForANewSession)?.sheet = sheet
    }

    // The key for a new terminal, as the key for a new tab of a terminal app. It asks nothing:
    // the terminal starts next to the session that the window shows, see `NewTerminalPlace`. A
    // sheet or a question is about something else, so the key does nothing then.
    func startATerminalUnlessLocked() {
        guard !lock.isLocked, sheet == nil, let place = placeOfANewTerminal(), let portal = portal(place.haven) else {
            return
        }
        // The window shows the new session when Haven started it.
        showTheSessionsOf(place.haven)
        portal.startSession(in: place.project, group: place.group, program: .terminal)
    }

    // Cmd+F. A sheet or a question is about something else, so the key does nothing then. The session of a
    // different person has no search.
    func findInTheSession() {
        if !lock.isLocked, sheet == nil, !activePortal.onlyLooks {
            find.open()
        }
    }

    // With a Haven, only a place on that Haven.
    func placeOfANewTerminal(on slot: HavenSlot? = nil) -> NewTerminalPlace<HavenSlot>? {
        let shown = screen == .sessions ? activePortal.selection.map { (haven: active, session: $0) } : nil
        let havens = (slot.map { [$0] } ?? slots).compactMap { slot in
            portal(slot).map { (haven: slot, snapshot: $0.snapshot, isConnected: $0.takesChanges) }
        }
        return NewTerminalPlace.find(shown: shown, havens: havens)
    }

    // The text size of each terminal on this Mac. Each Haven has a model, and they share the
    // setting.
    var textSize: TerminalTextSize {
        activePortal.textSize
    }

    // The size that the setting "Text size" shows. macOS draws a terminal with 13 points when the
    // config has no size.
    var shownTextSize: Float {
        textSize.chosen ?? textSize.ofTheConfig ?? 13
    }

    func setTextSize(_ size: Float) {
        for slot in everySlot {
            portal(slot)?.setTextSize(size)
        }
    }

    var search: SessionSearch {
        SessionSearch(searchText)
    }

    // The count next to "Overview" in the sidebar.
    var sessionsThatNeedTheUser: Int {
        slots.reduce(0) { $0 + (portal($1)?.countOfSessionsThatNeedTheUser ?? 0) }
    }

    // "Acme Booking API", or "Mac mini › Acme Booking API" with more Havens, as in the designs. A
    // session in a group ends with its group: "Acme Booking API › PR Reviews". The place of a shared session
    // names its Haven already.
    func place(of session: SessionSummary, in slot: HavenSlot) -> String {
        let project = portal(slot)?.path(of: session) ?? ""
        guard hasMoreHavens, portal(slot)?.onlyLooks != true else {
            return project
        }
        return project.isEmpty ? name(of: slot) : "\(name(of: slot)) › \(project)"
    }

    // MARK: - The chosen session

    func select(_ session: SessionID, in slot: HavenSlot) {
        guard let portal = portal(slot) else {
            return
        }
        makeActive(slot)
        portal.selection = session
        screen = .sessions
    }

    // A new session of this Haven is the next session that the window shows, and the sidebar shows
    // its row.
    func showTheSessionsOf(_ slot: HavenSlot) {
        collapsedHavens.remove(slot)
        makeActive(slot)
        screen = .sessions
    }

    private func makeActive(_ slot: HavenSlot) {
        if slot != active {
            portal(slot)?.takeTheStoredTextSize()
        }
        active = slot
    }

    // The menu bar panel and a notification choose a session from outside the window.
    func show(_ session: SessionID, in slot: HavenSlot) {
        guard let portal = portal(slot) else {
            return
        }
        showTheSessionsOf(slot)
        portal.show(session)
    }

    // True for the row of the session that the window shows.
    func isShown(_ session: SessionID, in slot: HavenSlot) -> Bool {
        screen == .sessions && slot == active && portal(slot)?.selection == session
    }

    // MARK: - The rename in the row

    // A double click on the row of a session, a group or a project makes its name a field in the
    // row, as in the three drawings "Rename in the sidebar". An ended session keeps its name, as
    // "Rename…" of its menu is off. A Haven with no connection can take no name.
    func renameInTheRow(_ row: RowWithAName, in slot: HavenSlot) {
        guard let portal = portal(slot), portal.takesChanges, portal.snapshot.canRename(row) else {
            return
        }
        renamedRow = RenamedRow(slot: slot, row: row)
    }

    func isRenamedInTheRow(_ row: RowWithAName, in slot: HavenSlot) -> Bool {
        renamedRow == RenamedRow(slot: slot, row: row) && portal(slot)?.snapshot.canRename(row) == true
    }

    // Return, or a click outside the field. A name of a session from the user stays: the session
    // cannot change it anymore, as after a rename in the sheet with its switch off.
    func saveTheNameOfTheRow(_ typed: String) {
        guard let renamed = renamedRow else {
            return
        }
        renamedRow = nil
        guard let portal = portal(renamed.slot) else {
            return
        }
        switch renamed.row {
        case .session(let id):
            if let session = portal.snapshot.session(id), !session.isEnded, let name = TypedRowName.nameToSave(typed: typed, shown: session.displayName) {
                portal.rename(session, to: name, programCanChangeTheName: false)
            }
        case .project(let id):
            if let project = portal.snapshot.project(id), let name = TypedRowName.nameToSave(typed: typed, shown: project.name) {
                portal.rename(project, to: name)
            }
        case .group(let id):
            if let group = portal.snapshot.group(id), let name = TypedRowName.nameToSave(typed: typed, shown: group.name) {
                portal.rename(group, to: name)
            }
        }
    }

    // Esc.
    func stopTheRenameInTheRow() {
        renamedRow = nil
    }

    // MARK: - The drag of a row

    // The start of a drag of a row. The row of a selected session takes the other selected sessions
    // with it.
    func dragStarted(_ item: SidebarDrag.Item, in slot: HavenSlot, session: DragSession.ID?) {
        let dragged: SidebarDrop.Dragged? = switch item {
        case .session(let id): .sessions(sessionsToDrag(from: id, in: slot))
        case .group(let id): .group(id)
        case .project(let id): .project(id)
        case .haven: nil
        }
        drag = SidebarDrag(slot: slot, item: item, dragged: dragged, session: session)
    }

    // The end of a drag, also with no drop or outside the rows. After a drag with no drop, the end
    // comes when the image is back at its row. A new drag can start before that and stays.
    func dragEnded(_ session: DragSession.ID) {
        if drag?.session == session {
            drag = nil
        }
    }

    // The pointer is over a row at `height`: 0 is the top edge of the row and 1 is its bottom
    // edge. True when the row takes the drop there. The row of a Haven has no `row` and no
    // `project`.
    @discardableResult
    func dragIsOver(_ row: SidebarDrop.Row?, at height: Double, of project: UUID?, rows: [ListedRow], in slot: HavenSlot) -> Bool {
        guard drag != nil else {
            return false
        }
        let target = SidebarDrag.Target(slot: slot, row: row, drop: placeOfADrop(on: row, at: height, of: project, rows: rows, in: slot))
        // The pointer reports each small move. A view must draw again only for a new place.
        if drag?.target != target {
            drag?.target = target
        }
        return target.drop != nil
    }

    func dragLeft(_ row: SidebarDrop.Row?, in slot: HavenSlot) {
        if drag?.target?.slot == slot, drag?.target?.row == row {
            drag?.target = nil
        }
    }

    // True when the drop sent a request to Haven or moved a Haven.
    func drop(on row: SidebarDrop.Row?, at height: Double, of project: UUID?, rows: [ListedRow], in slot: HavenSlot) -> Bool {
        let drop = placeOfADrop(on: row, at: height, of: project, rows: rows, in: slot)
        let moved = drag?.slot
        drag = nil
        switch drop {
        case .inTheHaven(let drop):
            portal(slot)?.perform(drop.move)
            if case .sessions(let sessions, _, _, _, _) = drop.move {
                selectionWasUsed(for: sessions)
            }
            return true
        case .haven(let next):
            if let moved {
                orderOfTheHavens = ownSlots.moving(moved, before: next)
            }
            return true
        case nil:
            return false
        }
    }

    private func placeOfADrop(on row: SidebarDrop.Row?, at height: Double, of project: UUID?, rows: [ListedRow], in slot: HavenSlot) -> SidebarDrag.Drop? {
        guard let drag else {
            return nil
        }
        guard let dragged = drag.dragged else {
            return placeOfADraggedHaven(drag.slot, on: row, at: height, in: slot)
        }
        // A Haven with no connection can move nothing.
        guard let row, let project, drag.slot == slot, let portal = portal(slot), portal.takesChanges else {
            return nil
        }
        return portal.snapshot.drop(of: dragged, on: row, at: height, of: project, rows: rows).map { .inTheHaven($0) }
    }

    // The row of a Haven and the rows below it are one block. The top half of the block puts the
    // dragged Haven above it, and the bottom half below it. A Haven with no connection moves too,
    // because Portal keeps this order itself. The shared sessions of a different person are always below the
    // Havens of the user.
    private func placeOfADraggedHaven(_ dragged: HavenSlot, on row: SidebarDrop.Row?, at height: Double, in slot: HavenSlot) -> SidebarDrag.Drop? {
        let havens = ownSlots
        guard dragged != slot, havens.contains(slot) else {
            return nil
        }
        let rows = rowsOfTheHaven(slot)
        let index = row.map { rows.firstIndex(of: $0).map { $0 + 1 } ?? rows.count } ?? 0
        guard (Double(index) + height) / Double(rows.count + 1) >= 0.5 else {
            return .haven(before: slot)
        }
        return .haven(before: havens.drop { $0 != slot }.dropFirst().first { $0 != dragged })
    }

    // The rows below the row of the Haven, as the sidebar shows them.
    private func rowsOfTheHaven(_ slot: HavenSlot) -> [SidebarDrop.Row] {
        guard !collapsedHavens.contains(slot), let portal = portal(slot) else {
            return []
        }
        return portal.snapshot.sidebarRows(collapsed: portal.collapsedProjects)
    }

    // The mark that this row shows for the place of a drop. The line of a dragged group or project
    // can be at a different row than the row below the pointer.
    func dropMark(on row: SidebarDrop.Row, in slot: HavenSlot) -> SidebarDrop.Mark? {
        guard let target = drag?.target, target.slot == slot, case .inTheHaven(let drop) = target.drop else {
            return nil
        }
        switch drop.mark {
        case .frame(let marked), .line(let marked, _, _), .lineOfAProject(let marked, _):
            return marked == row ? drop.mark : nil
        }
    }

    // The line for the place of a dragged Haven: above the row of the next Haven, or below the last
    // row of the last Haven of the user. The row of a Haven has no `row`.
    func lineOfAHaven(on row: SidebarDrop.Row?, in slot: HavenSlot) -> SidebarDrop.Edge? {
        guard case .haven(let next) = drag?.target?.drop else {
            return nil
        }
        if let next {
            return next == slot && row == nil ? .above : nil
        }
        return slot == ownSlots.last && row == rowsOfTheHaven(slot).last ? .below : nil
    }

    // True for each dragged row, and for each row below a dragged group, project or Haven.
    func isDragged(_ row: ListedRow, of project: UUID, in slot: HavenSlot) -> Bool {
        guard let drag, drag.slot == slot else {
            return false
        }
        switch drag.dragged {
        case .sessions(let sessions): return row.session.map { sessions.contains($0.id) } ?? false
        case .group(let group): return row.topLevelItem == .group(group)
        case .project, nil: return isDragged(project: project, in: slot)
        }
    }

    // The same for the row of a project, and for the row of a Haven with no project.
    func isDragged(project: UUID?, in slot: HavenSlot) -> Bool {
        guard let drag, drag.slot == slot else {
            return false
        }
        return drag.item == .haven || project.map { drag.item == .project($0) } ?? false
    }

    // MARK: - The rows of the sidebar

    // The sessions of each Haven, as the sidebar shows them.
    var sidebarRows: SidebarRows<HavenSlot> {
        let listed = listed
        let parts = listed.all.compactMap { slot -> (haven: HavenSlot, sessions: [SessionID])? in
            guard let portal = portal(slot) else {
                return nil
            }
            // A search shows each session that it finds, also in a collapsed project.
            guard search.isEmpty else {
                return (slot, portal.snapshot.sessions(matching: search).map(\.id))
            }
            // Only a Haven of the user has a row of its own that closes.
            let isCollapsed = listed.hasMoreHavens && listed.own.contains(slot) && collapsedHavens.contains(slot)
            return (slot, isCollapsed ? [] : portal.snapshot.sidebarSessions(collapsed: portal.collapsedProjects))
        }
        return SidebarRows(parts)
    }

    // The session of the window. Nil while the window shows a different screen.
    var shownRow: SidebarRows<HavenSlot>.Row? {
        screen == .sessions ? activePortal.selection.map { SidebarRows<HavenSlot>.Row(haven: active, session: $0) } : nil
    }

    // The arrow keys go through the rows of each Haven.
    func showSession(_ step: SidebarStep) {
        guard let next = sidebarRows.row(step, from: shownRow) else {
            return
        }
        select(next.session, in: next.haven)
    }

    // A link to a session, from the Haven app or from a notification. The session can be of each
    // Haven. Portal can start because of the link. Then the sessions are not there yet, and only
    // the Haven on this Mac can have it.
    func open(_ link: URL) {
        if PortalLink(link) == .checkForUpdates {
            AppUpdater.shared.check()
            return
        }
        guard case .session(let id) = PortalLink(link) else {
            return
        }
        // A Haven chooses the ids of its sessions. So the Havens of this user come first.
        if let slot = (ownSlots + slots).first(where: { portal($0)?.snapshot.listsSession(id) == true }) {
            show(id, in: slot)
            return
        }
        showTheSessionsOf(.thisMac)
        local.open(link)
    }

    // MARK: - The window

    func windowChanged(isOpen: Bool) {
        for slot in everySlot {
            portal(slot)?.hasWindow = isOpen
            if !isOpen {
                portal(slot)?.sheet = nil
            }
        }
        if !isOpen {
            addsAHaven = false
            removesHaven = nil
            removesDevice = nil
        }
    }

    // Nil for a Haven that is only offline, and for a Haven on a different Mac.
    func appThatNeedsAnUpdate(toReach slot: HavenSlot) -> AppPair.App? {
        guard slot == .thisMac, local.isOffline else {
            return nil
        }
        return AppPairOnThisMac.shared.appThatNeedsAnUpdate
    }

    func update(_ app: AppPair.App) {
        switch app {
        case .portal: AppUpdater.shared.check()
        case .haven: WebLinkOpener.open(AppUpdates.newestRelease)
        }
    }

    // The most probable reason that this Mac cannot reach a Haven on a different Mac. Nil for
    // the Haven on this Mac, which Portal reaches without a network.
    func reachProblem(of slot: HavenSlot) -> ReachProblem? {
        guard let haven = pairedHaven(slot) else {
            return nil
        }
        let homeAddresses = haven.addresses.filter { $0.kind == .homeNetwork }.map(\.address)
        return DeviceNetworks.current().problem(reaching: homeAddresses)
    }

    var sheet: WindowSheet? {
        get {
            if addsAHaven {
                return .addAHaven
            }
            if let removesHaven {
                return .removeHaven(removesHaven)
            }
            if let removesDevice {
                return .removeDevice(removesDevice)
            }
            for slot in everySlot {
                if let sheet = portal(slot)?.sheet {
                    return .ofAHaven(slot, sheet)
                }
            }
            return nil
        }
        set {
            guard newValue == nil else {
                return
            }
            addsAHaven = false
            removesHaven = nil
            removesDevice = nil
            for slot in everySlot {
                portal(slot)?.sheet = nil
            }
        }
    }

    var problem: String? {
        get {
            everySlot.lazy.compactMap { self.portal($0)?.problem }.first
        }
        set {
            guard newValue == nil else {
                return
            }
            for slot in everySlot {
                portal(slot)?.problem = nil
            }
        }
    }

    // MARK: - Removing a Haven

    func remove(_ haven: UUID) {
        removesHaven = nil
        paired.remove(haven)
    }

    private func forgot(_ haven: UUID) {
        let slot = HavenSlot.paired(haven)
        collapsedHavens.remove(slot)
        orderOfTheHavens.removeAll { $0 == slot }
        if active == slot {
            active = .thisMac
        }
        if chosenOnTheHavensScreen == slot {
            chosenOnTheHavensScreen = .thisMac
        }
        if templatesHaven == slot {
            templatesHaven = .thisMac
        }
    }
}
