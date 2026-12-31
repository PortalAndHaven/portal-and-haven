import Foundation
import HavenCore
import Sentry
import Testing
@testable import HavenCrashReports

struct CrashReportsTests {
    private static let home = "/Users/jdoe"

    private static func crash() -> Event {
        Event(level: .fatal)
    }

    @Test func aTextLosesTheHomeFolderAndKeepsABundleID() {
        #expect(CrashReports.anonymized("Crash in /Users/jdoe/Development/shop", home: Self.home) == "Crash in ~/Development/shop")
        #expect(CrashReports.anonymized("nl.jdoe.haven", home: Self.home) == "nl.jdoe.haven")
    }

    @Test func aReportHoldsNoNamesOfTheUserOrTheDevice() throws {
        let event = Self.crash()
        let exception = Exception(value: "Fatal error at \(Self.home)/Sites/shop", type: "EXC_BREAKPOINT")
        let frame = Frame()
        frame.package = "\(Self.home)/Applications/Haven.app/Contents/MacOS/Haven"
        frame.vars = ["name": "a value of the app"]
        exception.stacktrace = SentryStacktrace(frames: [frame], registers: [:])
        let image = DebugMeta()
        image.codeFile = "\(Self.home)/Applications/Haven.app/Contents/MacOS/Haven"
        event.exceptions = [exception]
        event.debugMeta = [image]
        event.serverName = "My Mac"
        event.user = User(userId: "installation")
        event.extra = ["note": "a value of the app"]
        event.breadcrumbs = [Breadcrumb(level: .info, category: "click")]
        event.context = [
            "device": ["name": "My MacBook", "model": "Mac16,1", "locale": "nl_NL", "timezone": "Europe/Amsterdam", "memory_size": 1024, "arch": ["a value of the app"]],
            "app": ["app_name": "Haven", "device_app_hash": "b0af", "path": "\(Self.home)/Applications", "app_start_time": "2026-12-30"],
            "os": ["name": "macOS", "version": "27.2", "rooted": false],
            "culture": ["locale": "nl_NL", "timezone": "Europe/Amsterdam"],
            "user info": ["NSTargetObjectUserInfoKey": "a value of the app"],
        ]

        let report = try #require(CrashReports.anonymized(event, home: Self.home, names: NameRemoval()))

        #expect(report.serverName == nil)
        #expect(report.user == nil)
        #expect(report.extra == nil)
        #expect(report.breadcrumbs == nil)
        #expect(report.exceptions?.first?.value == "Fatal error at ~/Sites/shop")
        #expect(report.exceptions?.first?.stacktrace?.frames.first?.package == "~/Applications/Haven.app/Contents/MacOS/Haven")
        #expect(report.exceptions?.first?.stacktrace?.frames.first?.vars == nil)
        #expect(report.debugMeta?.first?.codeFile == "~/Applications/Haven.app/Contents/MacOS/Haven")
        #expect(report.context as? [String: [String: String]] == [
            "device": ["model": "Mac16,1"],
            "app": ["app_name": "Haven"],
            "os": ["name": "macOS", "version": "27.2"],
        ])
    }

    @Test func aReportHoldsNoValueOfTheProcessor() throws {
        let registers = ["x0": "0x0000006f6c6c6568"]
        let event = Self.crash()
        let exception = Exception(value: "Crash", type: "SIGSEGV")
        exception.stacktrace = SentryStacktrace(frames: [Frame()], registers: registers)
        event.exceptions = [exception]
        let thread = SentryThread(threadId: 1)
        thread.stacktrace = SentryStacktrace(frames: [Frame()], registers: registers)
        event.threads = [thread]
        event.stacktrace = SentryStacktrace(frames: [Frame()], registers: registers)

        let report = try #require(CrashReports.anonymized(event, home: Self.home, names: NameRemoval()))

        #expect(report.exceptions?.first?.stacktrace?.registers == [:])
        #expect(report.threads?.first?.stacktrace?.registers == [:])
        #expect(report.stacktrace?.registers == [:])
        #expect(!"\(report.serialize())".contains("6f6c6c6568"))
    }

    @Test func aReportHoldsNoNameOfASessionAProjectOrAHaven() throws {
        let names: Set<String> = ["TT-412 payment retry", "Acme Booking API", "Mac mini of Jo", "/Users/jdoe/Development/acme-booking"]
        let event = Self.crash()
        event.message = SentryMessage(formatted: "Lost TT-412 payment retry on Mac mini of Jo")
        let exception = Exception(value: "No place for acme booking api in /Users/jdoe/Development/acme-booking", type: "SIGTRAP")
        exception.mechanism = Mechanism(type: "signal")
        exception.mechanism?.desc = "TT-412 payment retry"
        exception.mechanism?.data = ["name": "TT-412 payment retry"]
        event.exceptions = [exception]
        let thread = SentryThread(threadId: 1)
        thread.name = "Acme Booking API"
        event.threads = [thread]

        let report = try #require(CrashReports.anonymized(event, home: Self.home, names: NameRemoval(ofThisRun: names)))

        #expect(report.message?.formatted == "Lost … on …")
        #expect(report.exceptions?.first?.value == "No place for … in …")
        #expect(report.exceptions?.first?.mechanism?.desc == "…")
        #expect(report.exceptions?.first?.mechanism?.data == nil)
        #expect(report.threads?.first?.name == "…")
    }

    // The path of the app must stay whole, also when a project has the name of the app.
    @Test func aNameDoesNotChangeThePlaceOfTheCrash() throws {
        let event = Self.crash()
        let frame = Frame()
        frame.package = "/Applications/Portal.app/Contents/MacOS/Portal"
        frame.function = "PortalModel.refresh()"
        let exception = Exception(value: "Crash", type: "SIGSEGV")
        exception.stacktrace = SentryStacktrace(frames: [frame], registers: [:])
        event.exceptions = [exception]
        event.tags = ["app": "portal-mac"]

        let names = NameRemoval(ofThisRun: ["Portal", "portal-mac"], ofTheRunBefore: HashedNames(salt: HashedNames.newSalt(), namesInPlainText: ["Portal", "portal-mac"]))
        let report = try #require(CrashReports.anonymized(event, home: Self.home, names: names))

        #expect(report.exceptions?.first?.stacktrace?.frames.first?.package == "/Applications/Portal.app/Contents/MacOS/Portal")
        #expect(report.exceptions?.first?.stacktrace?.frames.first?.function == "PortalModel.refresh()")
        #expect(report.tags?["app"] == "portal-mac")
    }

    @Test func anEventThatIsNoCrashDoesNotGo() {
        #expect(CrashReports.anonymized(Event(level: .error), home: Self.home, names: NameRemoval()) == nil)
        #expect(CrashReports.anonymized(Event(level: .info), home: Self.home, names: NameRemoval()) == nil)
        #expect(CrashReports.anonymized(Self.crash(), home: Self.home, names: NameRemoval()) != nil)
    }

    @Test func onlyAnInstalledAppSendsByItself() {
        #expect(CrashReports.sends(isOn: true, variant: .release, debugSettingIsOn: false))
        #expect(!CrashReports.sends(isOn: false, variant: .release, debugSettingIsOn: true))
        #expect(!CrashReports.sends(isOn: true, variant: .dev, debugSettingIsOn: false))
        #expect(CrashReports.sends(isOn: true, variant: .dev, debugSettingIsOn: true))
        #expect(!CrashReports.sends(isOn: false, variant: .dev, debugSettingIsOn: true))
    }

    @Test func theSwitchStartsOnInEachAppAndKeepsTheChoiceOfTheUser() throws {
        let name = "crash-reports-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        #expect(CrashReports.isOn(for: .haven, in: defaults))
        #expect(CrashReports.isOn(for: .portalForMac, in: defaults))
        #expect(CrashReports.isOn(for: .portalForIPhone, in: defaults))

        defaults.set(false, forKey: CrashReports.setting)
        #expect(!CrashReports.isOn(for: .haven, in: defaults))
        #expect(!CrashReports.isOn(for: .portalForMac, in: defaults))
        #expect(!CrashReports.isOn(for: .portalForIPhone, in: defaults))
        defaults.set(true, forKey: CrashReports.setting)
        #expect(CrashReports.isOn(for: .portalForIPhone, in: defaults))
    }

    @Test func theReleaseNamesTheAppTheVersionAndTheBuild() {
        let info: [String: Any] = ["CFBundleShortVersionString": "1.2.0", "CFBundleVersion": "120"]
        #expect(CrashReports.releaseName(of: .haven, info: info) == "haven@1.2.0+120")
        #expect(CrashReports.releaseName(of: .portalForIPhone, info: info) == "portal-iphone@1.2.0+120")
        #expect(CrashReports.releaseName(of: .portalForMac, info: [:]) == "portal-mac@0+0")
    }
}

struct PrivateNamesTests {
    private static func file() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "private-names-\(UUID().uuidString)/names.json", directoryHint: .notDirectory)
    }

    @Test func theLongestNameGoesFirst() {
        let names: Set<String> = ["Acme", "Acme Booking API"]
        #expect(PrivateNames.removed(names, from: "In Acme Booking API of Acme.") == "In … of ….")
    }

    @Test func aNameOfOneOrTwoLettersStays() {
        #expect(PrivateNames.removed(["ab", "x", "abc"], from: "ab x abc") == "ab x …")
    }

    // The names of one run in a file, and the names object of the next start, which read that file.
    private static func nextStart(after names: Set<String>, in file: URL) -> PrivateNames {
        let first = PrivateNames()
        first.use(file)
        first.remember(names, from: "one")
        let next = PrivateNames()
        next.use(file)
        return next
    }

    @Test func theFileHasNoNameThatAPersonCanRead() throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let plain: Set<String> = ["TT-412 payment retry", "Acme Booking API", "/Users/jdoe/Development/acme-booking"]

        let names = PrivateNames()
        names.use(file)
        names.remember(plain, from: "one")

        let data = try Data(contentsOf: file)
        let text = String(decoding: data, as: UTF8.self).lowercased()
        let stored = try JSONDecoder().decode(HashedNames.self, from: data)
        for name in plain {
            #expect(!text.contains(name.lowercased()))
            #expect(!text.contains(name.lowercased().replacing("/", with: "\\/")))
            #expect(!text.contains(Data(name.utf8).base64EncodedString().lowercased()))
            #expect(!text.contains(Data(name.lowercased().utf8).base64EncodedString().lowercased()))
        }
        #expect(stored.salt.count == 32)
        #expect(Set(stored.names.map(\.count)) == Set(plain.map(\.count)))
        #expect(stored.names.count == 3)
        #expect(stored.names.allSatisfy { $0.hash.count == 32 })
    }

    @Test func eachRunHasASaltOfItsOwn() throws {
        let first = HashedNames(salt: HashedNames.newSalt(), namesInPlainText: ["Acme Booking API"])
        let second = HashedNames(salt: HashedNames.newSalt(), namesInPlainText: ["Acme Booking API"])

        #expect(first.salt != second.salt)
        #expect(first.names.map(\.hash) != second.names.map(\.hash))
    }

    @Test func theNextStartRemovesANameOfTheRunBefore() throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let next = Self.nextStart(after: ["TT-412 payment retry", "Acme Booking API", "ab"], in: file)

        #expect(next.removal.ofThisRun.isEmpty)
        #expect(next.removal.removed(from: "Lost TT-412 payment retry of Acme Booking API, ab") == "Lost … of …, ab")
    }

    @Test func aNameOfTheRunBeforeLeavesATextWithADifferentCaseToo() throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let next = Self.nextStart(after: ["Acme Booking API", "Café Émile"], in: file)

        #expect(next.removal.removed(from: "No place for ACME booking api.") == "No place for ….")
        #expect(next.removal.removed(from: "In CAFÉ émile now") == "In … now")
        // The same letter in the two forms of Unicode: one character, or a letter with a mark.
        #expect(next.removal.removed(from: "In Cafe\u{301} E\u{301}mile now") == "In … now")
    }

    @Test func aNameOfTheRunBeforeThatIsAPartOfALongerNameLeavesNoRest() throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let next = Self.nextStart(after: ["Acme", "Acme Booking API", "Booking"], in: file)

        #expect(next.removal.removed(from: "In Acme Booking API of Acme, Booking.") == "In … of …, ….")
    }

    @Test func aTextWithNoNameOfTheRunBeforeStaysTheSame() throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let text = "Portal/DebugLaunch.swift:145: Fatal error: Index out of range 😀 in Ünïcode\n"

        let next = Self.nextStart(after: ["Acme Booking API", "TT-412 payment retry", "Index out of the range"], in: file)

        #expect(next.removal.removed(from: text) == text)
        #expect(NameRemoval().removed(from: text) == text)
    }

    @Test func twoNamesNextToEachOtherGetTwoMarks() {
        let names = HashedNames(salt: HashedNames.newSalt(), namesInPlainText: ["Acme", "Booking"])
        #expect(names.removed(from: "AcmeBooking x Acme Booking") == "…… x … …")
    }

    // The removal hashes each part of a text. So it does not check a text with no end.
    @Test func theRestOfATextThatIsTooLongDoesNotStay() {
        let names = HashedNames(salt: HashedNames.newSalt(), namesInPlainText: ["Acme Booking API"])
        let start = String(repeating: "a", count: HashedNames.longestText - 20) + " Acme Booking API "
        let long = start + String(repeating: "b", count: 50) + "Acme Booking API"

        let result = names.removed(from: long)

        #expect(result == String(repeating: "a", count: HashedNames.longestText - 20) + " … " + "bb…")
        #expect(HashedNames(salt: names.salt, names: []).removed(from: long) == long)
    }

    @Test func theRemovalFromTheLongestTextWithEachLengthOfANameIsFast() {
        let plain = (PrivateNames.shortestName...PrivateNames.longestName).map { String(repeating: "n", count: $0 - 1) + "x" }
        let names = HashedNames(salt: HashedNames.newSalt(), namesInPlainText: plain)
        let text = String((0..<HashedNames.longestText).map { _ in "abcdefghij klmnop".randomElement() ?? "a" })
        let clock = ContinuousClock()

        let time = clock.measure {
            _ = names.removed(from: text)
        }

        #expect(time < .seconds(2))
    }

    @Test func aNewListOfOnePartReplacesItsOldList() throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let names = PrivateNames()
        names.use(file)
        names.remember(["First name", "Second name"], from: "one")
        names.remember(["Other name"], from: "two")
        names.remember(["Second name"], from: "one")

        #expect(names.removal.ofThisRun == ["Second name", "Other name"])
        let next = PrivateNames()
        next.use(file)
        #expect(next.removal.removed(from: "First name, Second name, Other name") == "First name, …, …")
    }

    // A report of the run before goes a moment after the start. Its names must stay known.
    @Test func theNamesOfTheRunBeforeStayForThisRun() throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let next = Self.nextStart(after: ["Old session"], in: file)
        next.remember(["New session"], from: "one")

        #expect(next.removal.removed(from: "Old session and New session") == "… and …")
        let afterThat = PrivateNames()
        afterThat.use(file)
        #expect(afterThat.removal.removed(from: "Old session and New session") == "Old session and …")
    }

    @Test func withTheCrashReportsOffTheNamesStayInMemory() throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let names = PrivateNames()
        names.use(file)
        names.remember(["First name"], from: "one")
        names.stopUsingTheFile()
        CrashReports.removeStoredReports(in: file.deletingLastPathComponent())
        names.remember(["Later name"], from: "two")

        #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path(percentEncoded: false)))
        #expect(names.removal.ofThisRun == ["First name", "Later name"])
    }

    @Test func namesFromBeforeTheFileGoToTheFile() throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let names = PrivateNames()
        names.remember(["Early session"], from: "one")
        names.use(file)

        let next = PrivateNames()
        next.use(file)
        #expect(next.removal.removed(from: "An Early session.") == "An ….")
    }

    @Test func aReportOfTheRunBeforeLosesItsNames() throws {
        let file = Self.file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let next = Self.nextStart(after: ["TT-412 payment retry", "Acme Booking API", "/Users/jdoe/Development/acme-booking"], in: file)
        let event = Event(level: .fatal)
        event.exceptions = [Exception(value: "Test crash of tt-412 payment retry in Acme Booking API at /Users/jdoe/Development/acme-booking", type: "SIGTRAP")]

        let report = try #require(CrashReports.anonymized(event, home: "/Users/jdoe", names: next.removal))

        #expect(report.exceptions?.first?.value == "Test crash of … in … at …")
    }
}

#if os(macOS)
@Suite(.serialized)
struct ExceptionPortsTests {
    @Test func eachKindOfExceptionGetsBackItsPortFromBeforeAnotherHandler() throws {
        let before = ExceptionPorts.current()
        let kindsBefore = behaviorOfEachKindWithAPort(before.handlers)
        var handler = mach_port_t(MACH_PORT_NULL)
        try #require(mach_port_allocate(mach_task_self_, MACH_PORT_RIGHT_RECEIVE, &handler) == KERN_SUCCESS)
        try #require(mach_port_insert_right(mach_task_self_, handler, handler, mach_msg_type_name_t(MACH_MSG_TYPE_MAKE_SEND)) == KERN_SUCCESS)

        defer {
            mach_port_deallocate(mach_task_self_, handler)
            mach_port_mod_refs(mach_task_self_, handler, MACH_PORT_RIGHT_RECEIVE, -1)
        }

        task_set_exception_ports(mach_task_self_, ExceptionPorts.allKinds, handler, EXCEPTION_DEFAULT, THREAD_STATE_NONE)
        let installed = readAndRelease()
        let restored = before.restore()
        let after = readAndRelease()

        #expect(installed.allSatisfy { $0.port == handler })
        #expect(restored)
        #expect(!after.contains { $0.port == handler })
        #expect(behaviorOfEachKindWithAPort(after) == kindsBefore)
    }

    private func readAndRelease() -> [ExceptionPorts.Handler] {
        let handlers = ExceptionPorts.current().handlers

        for handler in handlers where handler.port != mach_port_t(MACH_PORT_NULL) {
            mach_port_deallocate(mach_task_self_, handler.port)
        }

        return handlers
    }

    private func behaviorOfEachKindWithAPort(_ handlers: [ExceptionPorts.Handler]) -> [Int: exception_behavior_t] {
        var kinds: [Int: exception_behavior_t] = [:]

        for handler in handlers where handler.port != mach_port_t(MACH_PORT_NULL) {
            for kind in 0..<32 where handler.mask & (1 << kind) != 0 {
                kinds[kind] = handler.behavior
            }
        }

        return kinds
    }
}
#endif
