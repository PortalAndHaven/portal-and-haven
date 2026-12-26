import Foundation
import Testing
@testable import HavenLink
@testable import HavenWire

struct AwakeTests {
    private let haven = HavenInfo(id: UUID(), name: "MacBook Pro")

    private func settings(_ json: String) throws -> HavenSettings {
        try JSONDecoder().decode(HavenSettings.self, from: Data(json.utf8))
    }

    @Test(arguments: [(true, AwakeTime.whileBusy), (false, .never)])
    func theSwitchOfAnOlderVersionBecomesAChoice(isOn: Bool, time: AwakeTime) throws {
        let settings = try settings(#"{"keepsMacAwake":\#(isOn)}"#)

        #expect(settings.awakeTime == time)
        #expect(!settings.awakeWithLidClosed)
    }

    @Test(arguments: [(AwakeTime.always, true), (.whileBusy, true), (.never, false)])
    func anOlderVersionStillFindsItsSwitch(time: AwakeTime, isOn: Bool) throws {
        let settings = HavenSettings(awakeTime: time)

        let stored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any]
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SentSettings(settings))) as? [String: Any]

        #expect(stored?["keepsMacAwake"] as? Bool == isOn)
        #expect(sent?["keepsMacAwake"] as? Bool == isOn)
    }

    @Test func aChoiceOfANewerVersionIsTheStandard() throws {
        #expect(try settings(#"{"keepsMacAwake":true,"awakeTime":"on_weekdays"}"#).awakeTime == .whileBusy)
    }

    @Test func theSwitchOfAnOlderClientKeepsTheChoiceAlways() {
        let always = HavenSettings(awakeTime: .always, awakeWithLidClosed: true)
        let never = HavenSettings(awakeTime: .never)

        #expect(always.changed(by: SentSettings(keepsMacAwake: true)) == always)
        #expect(always.changed(by: SentSettings(keepsMacAwake: false)).awakeTime == .never)
        #expect(never.changed(by: SentSettings(keepsMacAwake: true)).awakeTime == .whileBusy)
        #expect(always.changed(by: SentSettings(removesFiles: .never)).awakeChoice == always.awakeChoice)
    }

    @Test func alwaysAwakeCountsForTheLidAndGivesTheEarlierChoiceBack() {
        let never = AwakeChoice(time: .never, withLidClosed: false)

        let on = never.alwaysAwake(hasLid: true)

        #expect(on == AwakeChoice(time: .always, withLidClosed: true))
        #expect(on.isAlwaysAwake(hasLid: true))
        #expect(AwakeChoice.afterAlwaysAwake(never, hasLid: true) == never)
        #expect(AwakeChoice.afterAlwaysAwake(nil, hasLid: true) == .standard)
        #expect(AwakeChoice.afterAlwaysAwake(on, hasLid: true) == .standard)
    }

    @Test func aMacWithNoLidNeedsOnlyTheChoiceAlways() {
        let always = AwakeChoice(time: .always, withLidClosed: false)

        #expect(always.isAlwaysAwake(hasLid: false))
        #expect(!always.isAlwaysAwake(hasLid: true))
        #expect(AwakeChoice.standard.alwaysAwake(hasLid: false) == always)
    }

    @Test func theWarningTellsWhyTheMacSleeps() {
        let hot = SleepWarning(haven: haven, limit: .tooHot, time: .now)
        let low = SleepWarning(haven: haven, limit: .batteryLow, time: .now)

        #expect(hot.text == "MacBook Pro got too hot with its lid closed. Your sessions continue once you open the lid.")
        #expect(low.text == "The battery of MacBook Pro dropped below 20%. Your sessions continue once you open the lid.")
    }

    @Test func aNotificationGivesTheWarningOrTheNoteAndNotBoth() throws {
        let warning = SleepWarning(haven: haven, limit: .tooHot, time: Date(timeIntervalSince1970: 1_800_000_000))
        let note = SessionNote(haven: haven, session: .init("abcdefgh")!, sessionName: nil, project: "Shop", kind: .done, time: Date(timeIntervalSince1970: 1_800_000_000))
        func notification(_ payload: String?) -> [AnyHashable: Any] {
            ["ck": ["qry": ["af": [NoteCloud.payloadField: payload ?? ""]]]]
        }

        #expect(SleepWarning(notification: notification(warning.payload)) == warning)
        #expect(SessionNote(notification: notification(warning.payload)) == nil)
        #expect(SleepWarning(notification: notification(note.payload)) == nil)
        #expect(SessionNote(notification: notification(note.payload)) == note)
    }

    @Test func aLimitOfANewerVersionDoesNotBreakTheState() throws {
        let json = #"{"hasLid":true,"worksWithTheLidClosed":true,"limit":"too_wet","goesToSleep":true}"#

        let state = try JSONDecoder().decode(AwakeState.self, from: Data(json.utf8))

        #expect(state == AwakeState(hasLid: true, goesToSleep: true))
    }

    @Test func theMessagesArriveAsTheyWere() throws {
        let state = AwakeState(hasLid: true, worksWithTheLidClosed: false, limit: .batteryLow, goesToSleep: true)
        let warning = SleepWarning(haven: haven, limit: .batteryLow, time: Date(timeIntervalSince1970: 1_800_000_000))
        let messages: [LinkMessage] = [
            .hello(LinkHello(client: .portal, name: "Portal", followsAwake: true)),
            .state(LinkState(projects: [], sessions: [], awake: state)),
            .awakeChanged(state),
            .noteRequest(.write(request: 4, warning)),
        ]
        var decoder = LinkDecoder()

        decoder.append(messages.flatMap(LinkFrame.encode))

        for message in messages {
            #expect(try decoder.next() == message)
        }
    }
}
