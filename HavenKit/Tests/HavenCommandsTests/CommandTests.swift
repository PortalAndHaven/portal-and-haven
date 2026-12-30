import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenMCP
@testable import HavenWire

struct CommandTests {
    @Test func aCommandInAProjectRunsAndItsOutputCanBeRead() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        try haven.addShop()
        #expect(try haven.run("group", "add", "Reviews", "--project", "shop").output == "Added the group Reviews to Shop.\n")

        let started = try haven.run("start", "--detached", "--project", "Shop", "--group", "Reviews", "--name", "build", "--", "sleep 1; echo built-$((40+2))")
        let waited = try haven.run("wait", "build", "--timeout", "20")
        let read = try haven.run("read", "build", "--lines", "2")

        #expect(started.output.hasPrefix("Started the session build ("))
        #expect(waited.code == 0)
        #expect(waited.output.hasSuffix("is done.\n"))
        #expect(read.output.contains("built-42"))
        let listed = try haven.json(haven.run("list", "--json")).array?.first
        #expect(listed?["name"] == "build")
        #expect(listed?["project"] == "Shop")
        #expect(listed?["group"] == "Reviews")
        #expect(listed?["state"] == "idle")
        #expect(listed?["size"]?["columns"] == 120)
        #expect(try haven.run("list").output.contains("Shop › Reviews"))
        #expect(try haven.run("status", "build").output.contains("Project:  Shop › Reviews"))
    }

    @Test func anOptionThatStartDoesNotKnowStartsNoSession() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }

        let help = try haven.run("start", "--detached", "--help")
        let wrong = try haven.run("start", "--detached", "--projct", "Shop")

        #expect(help.code == 0)
        #expect(help.output.contains("USAGE: haven start"))
        #expect(wrong.code != 0)
        #expect(wrong.errors.contains("Unknown option --projct."))
        #expect(try haven.json(haven.run("list", "--json")).array?.isEmpty == true)
    }

    @Test func aProgramInAProjectGetsItsArgumentsAsTheyAre() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        try haven.addShop()

        let started = try haven.run("start", "--detached", "--project", "Shop", "--name", "words", "--", "printf", "<%s>", "", "it's", "two\nlines", "$HOME")

        #expect(started.code == 0)
        #expect(try haven.waitForText("<><it's><two\nlines><$HOME>", in: "words"))
    }

    @Test func anEmptyNameStartsNoSession() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        try haven.addShop()

        let started = try haven.run("start", "--detached", "--project", "Shop", "--name", " ", "--", "sleep 30")

        #expect(started.code != 0)
        #expect(started.errors.contains("The name of a session can't be empty."))
        #expect(try haven.json(haven.run("list", "--json")).array?.isEmpty == true)
    }

    @Test func aWaitWithATimeTellsThatTheCommandStillRuns() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let id = try haven.startTerminal("build", command: "sleep 30")

        let waited = try haven.run("wait", id, "--timeout", "1")

        #expect(waited.code == 1)
        #expect(waited.output == "The session build (\(id)) isn't finished yet.\n")
    }

    @Test func aTextAndKeysReachTheSession() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let id = try haven.startTerminal("work")
        #expect(try haven.waitForText("$", in: id))

        #expect(try haven.run("send", "work", "echo sent-$((1+1))").output == "Typed in the session work (\(id)).\n")
        #expect(try haven.waitForText("sent-2", in: id))
        #expect(try haven.run("send", "work", "echo keys-$((1+2))", "--no-enter").code == 0)
        #expect(try !haven.run("read", "work").output.contains("keys-3"))
        #expect(try haven.run("send", "work", "--key", "enter").code == 0)
        #expect(try haven.waitForText("keys-3", in: id))

        #expect(try haven.run("send", "work", "--key", "nothing").code != 0)
        #expect(try haven.run("send", "work").code != 0)
    }

    @Test func aSessionThatEndsEndsTheWait() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let id = try haven.startTerminal("work", command: "sleep 1; exit")

        let waited = try haven.run("wait", id, "--timeout", "20")

        #expect(waited.code == 0)
        #expect(waited.output == "The session work (\(id)) ended.\n")
    }

    @Test func aNameOfHavenFindsTheSessionInEachCommand() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let id = try haven.startTerminal("work")

        #expect(try haven.run("rename", "work", "Fix the login").code == 0)

        #expect(try haven.json(haven.run("status", "fix the LOGIN", "--json"))["id"]?.text == id)
        #expect(try haven.run("detach", "Fix the login").code == 0)
        #expect(try haven.run("end", "Fix the login").code == 0)
        #expect(try haven.run("status", "Fix the login").errors == "haven: There is no session with the id or the name Fix the login. Run `haven list` to see them.\n")
    }

    // A program can choose the name of its session, so it could take a text for a different session.
    @Test func aNameThatDiffersOnlyInCapitalsIsNoOtherName() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let first = try haven.startTerminal("deploy")
        let second = try haven.startTerminal("server")
        let third = try haven.startTerminal("other")
        #expect(try haven.run("rename", second, "Deploy").code == 0)
        #expect(try haven.run("rename", third, first).code == 0)

        let refused = try haven.run("send", "Deploy", "echo hello")

        #expect(refused.errors.hasPrefix("haven: More than one session has the name Deploy. Use an id: "))
        #expect(try haven.json(haven.run("status", first, "--json"))["id"]?.text == first)
        #expect(try haven.json(haven.run("status", second, "--json"))["id"]?.text == second)
    }

    @Test func aSessionMovesToAGroupAndBack() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let id = try haven.startTerminal("work")
        try haven.run("group", "add", "Reviews", "-p", "Shop")

        #expect(try haven.run("move", "work", "--group", "reviews").output == "Moved the session work (\(id)) to Shop › Reviews.\n")
        #expect(try haven.run("move", "work", "--project", "Home folder").output == "Moved the session work (\(id)) to Home folder.\n")
        #expect(try haven.run("move", "work").code != 0)
    }

    @Test func aNewSessionGoesToThePlaceOfTheCaller() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        try haven.addShop()
        try haven.run("group", "add", "Reviews", "-p", "Shop")
        let inAGroup = try #require(haven.json(haven.run("start", "--detached", "--json", "-g", "Reviews", "--", "sleep 30"))["id"]?.text)
        try haven.run("template", "add", "Plain", "--program", "terminal")

        let nextTo = try haven.json(haven.run("start", "--detached", "--json", "-t", "Plain", inside: inAGroup))
        let inTheFolder = try haven.json(haven.run("start", "--detached", "--json", "-t", "Plain", folder: haven.shop))
        let somewhere = try haven.json(haven.run("start", "--detached", "--json", "-t", "Plain", folder: "/usr"))

        #expect(nextTo["group"] == "Reviews")
        #expect(inTheFolder["project"] == "Shop")
        #expect(inTheFolder["group"] == nil)
        #expect(somewhere["project"] == "Home folder")
    }

    @Test func aTemplateAsksForItsValues() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        try haven.addShop()

        let added = try haven.run(
            "template", "add", "Ticket", "--program", "terminal", "--text", "echo ticket-{1}-{2}", "--question", "1=Ticket number", "--digits", "1",
            "--choices", "2=develop,main", "--project", "Shop", "--icon", "ticket"
        )

        #expect(added.output == "Added the template Ticket.\n")
        let template = try haven.json(haven.run("templates", "--json")).array?.first
        #expect(template?["values"] == [["number": 1, "question": "Ticket number", "kind": "number"], ["number": 2, "question": "Value 2", "kind": "choice", "choices": ["develop", "main"]]])
        #expect(template?["project"] == "Shop")
        #expect(try haven.run("start", "--detached", "-t", "ticket").errors == "haven: Ticket number (value 1 of the template Ticket) is missing.\n")
        #expect(try haven.run("start", "--detached", "-t", "ticket", "--value", "1=x").errors == "haven: Ticket number (value 1 of the template Ticket) must be a number.\n")
        #expect(try haven.run("start", "--detached", "-t", "ticket", "--value", "1=5", "--value", "2=other").errors.hasSuffix("must be one of these: develop, main.\n"))
        #expect(try haven.run("start", "--detached", "-t", "ticket", "--value", "1=5", "--value", "3=x").errors == "haven: The template Ticket has no value 3.\n")

        #expect(try haven.run("start", "--detached", "-t", "ticket", "--value", "1=5", "--name", "tick").code == 0)
        #expect(try haven.waitForText("ticket-5-develop\n", in: "tick"))

        #expect(try haven.run("template", "change", "Ticket", "--name", "Pick up", "--no-project").code == 0)
        let changed = try haven.json(haven.run("templates", "--json")).array?.first
        #expect(changed?["name"] == "Pick up")
        #expect(changed?["project"] == nil)
        #expect(changed?["values"] == template?["values"])
        #expect(try haven.run("template", "remove", "pick up").code == 0)
        #expect(try haven.run("templates").output.hasPrefix("No templates yet."))
    }

    @Test func aProjectWithSessionsIsRemovedOnlyWithTheOption() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        _ = try haven.startTerminal("work")

        #expect(try haven.run("project", "rename", "Shop", "Web shop").code == 0)
        let refused = try haven.run("project", "remove", "Web shop")
        #expect(refused.code == 1)
        #expect(refused.errors == "haven: 1 session of Web shop still runs. Add --end-sessions to end it.\n")
        #expect(try haven.run("project", "remove", "Web shop", "--end-sessions").code == 0)

        #expect(try !haven.run("projects").output.contains("Web shop"))
        #expect(haven.wait { SessionDirectory(paths: haven.paths).sessions().isEmpty })
    }

    @Test func theProjectsShowTheirGroupsBelowThem() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        try haven.addShop()
        try haven.run("group", "add", "Reviews", "-p", "Shop")
        #expect(try haven.run("group", "rename", "Reviews", "PR reviews").code == 0)

        let lines = try haven.run("projects").output.split(separator: "\n")

        #expect(lines.count == 4)
        #expect(lines[2].hasPrefix("Shop "))
        #expect(lines[3].hasPrefix("  PR reviews "))
        #expect(try haven.run("group", "remove", "PR reviews").code == 0)
        #expect(try !haven.run("projects").output.contains("PR reviews"))
    }

    @Test func aSettingOfHavenChangesAndShows() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }

        #expect(try haven.run("settings", "keep-mac-awake", "always").output == "Changed keep-mac-awake to always.\n")
        #expect(try haven.run("settings", "remove-files", "after-1-day").code == 0)
        #expect(try haven.run("settings", "mcp-access", "only-look").code == 0)
        #expect(try haven.run("settings", "colors-and-font", "portal-dark").code == 0)
        #expect(try haven.run("settings", "name", "Studio").code == 0)

        let values = try Dictionary(uniqueKeysWithValues: haven.json(haven.run("settings", "--json")).array?.map { ($0["name"]?.text ?? "", $0["value"]?.text ?? "") } ?? [])
        #expect(values["keep-mac-awake"] == "always")
        #expect(values["remove-files"] == "after-1-day")
        #expect(values["mcp-access"] == "only-look")
        #expect(values["colors-and-font"] == "portal-dark")
        #expect(values["name"] == "Studio")
        #expect(try haven.run("settings", "keep-mac-awake", "maybe").errors == "haven: The setting keep-mac-awake takes one of these: always, while-busy, never.\n")
        for (word, value) in [("off", "never"), ("on", "while-busy")] {
            #expect(try haven.run("settings", "keep-mac-awake", word).code == 0)
            #expect(try haven.run("settings", "keep-mac-awake").output.contains(value))
        }
        #expect(try haven.run("settings", "nothing", "on").code == 1)
        #expect(try haven.run("settings", "portal-lock", "on").errors == "haven: Portal isn't open on this Mac. Open Portal and try again.\n")
    }

    @Test func withoutHavenACommandSaysWhatToDo() throws {
        let haven = try ToolHaven(startsTheDaemon: false)
        defer { haven.cleanUp() }

        let result = try haven.run("projects")

        #expect(result.code == 1)
        #expect(result.errors == "haven: Haven isn't running. Open the Haven app and try again.\n")
    }

    @Test(arguments: [
        ["--project", "Shop", "--directory", "/tmp"],
        ["--project", "Shop", "--next-to", "abcd2345"],
        ["--template", "A", "--prompt", "b"],
        ["--prompt", "b", "--", "ls"],
        ["--value", "1=2"],
    ])
    func startRefusesOptionsThatDoNotGoTogether(options: [String]) throws {
        let haven = try ToolHaven(startsTheDaemon: false)
        defer { haven.cleanUp() }

        let result = try runStart(options, haven)

        #expect(result.code != 0)
        #expect(result.output.isEmpty)
    }

    private func runStart(_ options: [String], _ haven: ToolHaven) throws -> ToolHaven.Result {
        switch options.count {
        case 2: try haven.run("start", "--detached", options[0], options[1])
        default: try haven.run("start", "--detached", options[0], options[1], options[2], options.count > 3 ? options[3] : "")
        }
    }
}
