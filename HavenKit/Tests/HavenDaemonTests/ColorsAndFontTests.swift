import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// The setting "Colors and font" of a Haven: the Ghostty config or a theme of Portal.
struct ColorsAndFontStateTests {
    @Test func aStateFileOfBeforeTheThemesGetsTheGhosttyConfig() throws {
        let state = HavenState(havenName: "Test Mac", homeFolder: "/Users/someone")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any] ?? [:]
        json["colorsAndFont"] = nil

        let older = try JSONDecoder().decode(HavenState.self, from: JSONSerialization.data(withJSONObject: json))

        #expect(older.colorsAndFont == .fromHaven)
    }

    @Test func theChoiceStaysInTheStateFile() throws {
        var state = HavenState(havenName: "Test Mac", homeFolder: "/Users/someone")
        state.colorsAndFont = .portalLight

        let read = try JSONDecoder().decode(HavenState.self, from: JSONEncoder().encode(state))

        #expect(read.colorsAndFont == .portalLight)
    }

    @Test func aChoiceOfANewerVersionIsTheGhosttyConfig() throws {
        let choice = try JSONDecoder().decode([ColorsAndFont].self, from: Data(#"["portal_dark","portal_sepia"]"#.utf8))

        #expect(choice == [.portalDark, .fromHaven])
    }

    @Test func theSnapshotFollowsTheWelcomeAndEachChange() {
        var snapshot = HavenSnapshot()
        let before = snapshot.colorsAndFont

        snapshot.apply(.welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "Mac"), colorsAndFont: .fromHaven)))
        let atTheWelcome = snapshot.colorsAndFont
        let changed = snapshot.apply(.colorsAndFontChanged(ColorsAndFontChange(colorsAndFont: .portalDark)))

        #expect(before == nil)
        #expect(atTheWelcome == .fromHaven)
        #expect(changed)
        #expect(snapshot.colorsAndFont == .portalDark)
    }

    @Test func anOlderHavenGivesNoSetting() {
        var snapshot = HavenSnapshot()

        snapshot.apply(.welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "Mac"))))

        #expect(snapshot.colorsAndFont == nil)
    }
}

// The setting for the clients of the real daemon.
struct ColorsAndFontLinkTests {
    @Test func aChoiceReachesEachClientThatFollowsItAndStays() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let follower = try haven.client("follower", followsColorsAndFont: true)
        try follower.send(.watch)
        _ = try follower.state()
        let other = try haven.client("other", followsColorsAndFont: true)
        let atTheStart = follower.connection.welcome.colorsAndFont

        let request = other.nextRequest()
        try other.send(.changeColorsAndFont(ChangeColorsAndFont(request: request, colorsAndFont: .portalDark)))
        let done = try other.done(request)
        let told = try follower.wait { message -> ColorsAndFont? in
            guard case .colorsAndFontChanged(let change) = message else {
                return nil
            }
            return change.colorsAndFont
        }
        let later = try haven.client("later")

        #expect(atTheStart == .fromHaven)
        #expect(done != nil)
        #expect(told == .portalDark)
        #expect(later.connection.welcome.colorsAndFont == .portalDark)
    }

    @Test func aPortalOfBeforeTheThemesGetsNoMessageAboutThem() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let older = try haven.client("older")
        try older.send(.watch)
        _ = try older.state()
        let other = try haven.client("other", followsColorsAndFont: true)

        let request = other.nextRequest()
        try other.send(.changeColorsAndFont(ChangeColorsAndFont(request: request, colorsAndFont: .portalLight)))
        _ = try other.done(request)
        try other.send(.renameHaven(RenameHaven(request: other.nextRequest(), name: "After the theme")))
        let later = try older.wait { message -> HavenInfo? in
            guard case .havenChanged(let haven) = message else {
                return nil
            }
            return haven
        }

        #expect(later?.name == "After the theme")
        #expect(!older.received.contains { if case .colorsAndFontChanged = $0 { true } else { false } })
    }
}
