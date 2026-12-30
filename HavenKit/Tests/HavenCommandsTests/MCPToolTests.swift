import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCommands
@testable import HavenCore
@testable import HavenLink
@testable import HavenMCP
@testable import HavenWire

struct MCPToolTests {
    @Test func anAgentRunsACommandInASessionAndReadsItsOutput() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        try haven.addShop()
        let server = try ToolServer(haven)

        let started = try server.value("start_session", ["command": "sleep 1; echo built-$((40+2))", "project": "Shop", "name": "build"])
        let waited = try server.value("wait_for_session", ["session": "build", "seconds": 20])
        let read = try server.value("read_session", ["session": "build", "lines": 5])
        let listed = try server.value("list_sessions")["items"]?.array

        #expect(started["project"] == "Shop")
        #expect(waited["isFinished"] == true)
        #expect(read["text"]?.text?.contains("built-42") == true)
        #expect(listed?.count == 1)
        #expect(listed?.first?["id"] == started["id"])
        #expect(server.close() == 0)
    }

    // An AI tool needs a moment to start. The answer comes when it works on the prompt, so a wait after
    // it does not see a tool with nothing to do.
    @Test func anAgentStartsClaudeCodeWithAPromptAndWaitsForIt() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        try haven.addShop()
        let script = """
        #!/bin/sh
        sleep 1
        "$HAVEN_TOOL" report started --tool claude-code
        "$HAVEN_TOOL" report working --tool claude-code
        echo "prompt: $2"
        sleep 2
        "$HAVEN_TOOL" report done --tool claude-code
        exec sleep 60

        """
        try haven.makeClaude(script)
        let server = try ToolServer(haven)
        defer { _ = server.close() }

        let started = try server.value("start_session", ["prompt": "Fix the \"tests\"", "project": "Shop", "name": "fix"])
        let waited = try server.value("wait_for_session", ["session": "fix", "seconds": 20])
        let read = try server.value("read_session", ["session": "fix", "lines": 5])

        #expect(started["state"] == "working")
        #expect(waited["isFinished"] == true)
        #expect(waited["session"]?["state"] == "done")
        #expect(try haven.run("list").output.contains(" claude "))
        #expect(read["text"]?.text?.contains("prompt: Fix the \"tests\"") == true)
    }

    // This tool reports nothing. It tells its terminal what it does, as Codex does.
    @Test func anAgentStartsADifferentAIToolWithAPromptAndWaitsForIt() throws {
        let haven = try ToolHaven(startsTheDaemon: false)
        defer { haven.cleanUp() }
        try haven.addAdapter("test-tool", name: "Test Tool", program: "testtool", isOn: true)
        try haven.addAdapter("off-tool", name: "Off Tool", program: "offtool", isOn: false)
        try haven.makeTool("testtool", """
        #!/bin/sh
        sleep 1
        printf '\\033]7501;state=working\\007'
        echo "prompt: $2"
        sleep 2
        printf '\\033]7501;state=done\\007'
        exec sleep 60

        """)
        try haven.startDaemon()
        try haven.addShop()
        let server = try ToolServer(haven)
        defer { _ = server.close() }

        let started = try server.value("start_session", ["prompt": "Fix the \"tests\"", "program": "test", "project": "Shop", "name": "fix"])
        let waited = try server.value("wait_for_session", ["session": "fix", "seconds": 20])
        let read = try server.value("read_session", ["session": "fix", "lines": 5])
        let template = try server.value("save_template", ["name": "Review", "program": "Test Tool", "text": "Review it"])

        #expect(started["program"] == "Test Tool")
        #expect(started["state"] == "working")
        #expect(waited["session"]?["state"] == "done")
        #expect(read["text"]?.text?.contains("prompt: Fix the \"tests\"") == true)
        #expect(template["program"] == "Test Tool")
        #expect(try haven.run("template", "add", "Tests", "--program", "test-tool", "--text", "Run them").code == 0)
        #expect(try haven.run("templates").output.contains("Test Tool"))
        let refused = "This Haven can't start off-tool. It can start: terminal, claude, test-tool. The user can turn on a different AI tool in Haven's settings, under AI tools."
        #expect(try server.error("start_session", ["prompt": "Hello", "program": "off-tool", "project": "Shop"]) == refused)
        #expect(try haven.run("start", "--detached", "--project", "Shop", "--tool", "off-tool").errors.contains(refused))
    }

    @Test func anAgentTypesAndPressesKeys() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let id = JSONValue.string(try haven.startTerminal("work"))
        #expect(try haven.waitForText("$", in: "work"))
        let server = try ToolServer(haven)
        defer { _ = server.close() }

        _ = try server.value("send_text", ["session": id, "text": "echo sent-$((1+1))"])
        #expect(try haven.waitForText("sent-2", in: "work"))
        _ = try server.value("send_text", ["session": id, "text": "echo keys-$((1+2))", "press_enter": false])
        _ = try server.value("press_keys", ["session": id, "keys": ["enter"]])
        #expect(try haven.waitForText("keys-3", in: "work"))

        #expect(try server.error("press_keys", ["session": id, "keys": ["what"]])?.hasPrefix("what isn't a key.") == true)
        #expect(try server.error("send_text", ["session": id]) == "Give text.")
        #expect(try server.error("read_session", ["session": "other"]) == "There is no session with the id or the name other. Run `haven list` to see them.")
    }

    @Test func theAccessDecidesWhichToolsAnAgentHas() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let id = try haven.startTerminal("work")
        let server = try ToolServer(haven)
        defer { _ = server.close() }

        let standard = try server.tools()
        #expect(standard == HavenToolList.all.filter { $0.access <= .lookAndChange }.map(\.name))
        #expect(try server.error("end_session", ["session": .string(id)])?.contains("AI tools > MCP access") == true)

        #expect(try haven.run("settings", "mcp-access", "only-look").code == 0)
        #expect(try server.tools() == HavenToolList.all.filter { $0.access == .onlyLook }.map(\.name))
        #expect(try server.error("send_text", ["session": .string(id), "text": "ls"])?.hasPrefix("You can only look.") == true)

        let refused = try haven.run("settings", "mcp-access", "look-change-and-remove")
        #expect(refused.code == 1)
        #expect(refused.errors == "haven: You can give AI tools more access only in Haven's settings, under AI tools > MCP access.\n")
        #expect(try server.tools() == HavenToolList.all.filter { $0.access == .onlyLook }.map(\.name))

        #expect(try haven.run("settings", "mcp-access", "off").code == 0)
        #expect(try server.tools() == [])
        #expect(try server.error("list_sessions")?.hasPrefix("The user turned off Haven's tools") == true)
        #expect(try haven.run("settings", "mcp-access", "only-look").code == 1)

        try haven.chooseInTheApp(.lookChangeAndRemove)
        #expect(try server.tools() == HavenToolList.all.map(\.name))
        #expect(try server.value("end_session", ["session": .string(id)])["done"] == "Ended the session work.")
        #expect(haven.wait { SessionDirectory(paths: haven.paths).sessions().isEmpty })
    }

    @Test func onlyTheUserChangesTheAccess() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let server = try ToolServer(haven)
        defer { _ = server.close() }

        #expect(try server.error("change_setting", ["name": "mcp-access", "value": "look-change-and-remove"])?.hasPrefix("The user decides this") == true)

        #expect(try server.value("change_setting", ["name": "keep-mac-awake", "value": "off"])["done"] == "Changed keep-mac-awake to off.")
        let settings = try server.value("list_settings")
        #expect(settings["items"]?.array?.first { $0["name"] == "keep-mac-awake" }?["value"] == "never")
        #expect(settings["note"]?.text?.hasPrefix("Portal isn't open") == true)
    }

    @Test(arguments: ["home-network", "vpn"])
    func onlyTheHavenAppTurnsOnANetwork(name: String) throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let server = try ToolServer(haven)
        defer { _ = server.close() }

        #expect(try server.error("change_setting", ["name": .string(name), "value": "on"]) == "You can turn this on only in Haven's settings, under Network.")
        #expect(try haven.run("settings", name, "on").code == 1)
        #expect(try server.value("change_setting", ["name": .string(name), "value": "off"])["done"]?.text == "Changed \(name) to off.")
    }

    @Test func aPromptWithACommandNeedsTheWordOfTheAgent() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        try haven.addShop()
        try haven.makeClaude("""
        #!/bin/sh
        "$HAVEN_TOOL" report started --tool claude-code
        "$HAVEN_TOOL" report working --tool claude-code
        echo "prompt: $2"
        "$HAVEN_TOOL" report done --tool claude-code
        while read -r line; do echo "typed: $line"; done

        """)
        let server = try ToolServer(haven)
        defer { _ = server.close() }

        #expect(try server.error("start_session", ["prompt": "/review it", "project": "Shop"])?.hasPrefix("The text has the command /review") == true)
        #expect(try server.error("start_session", ["prompt": "Read @~/notes.md", "project": "Shop"])?.hasPrefix("The text has @~/notes.md.") == true)
        #expect(try server.value("list_sessions")["items"]?.array?.isEmpty == true)
        let id = try #require(server.value("start_session", ["prompt": "/review it", "project": "Shop", "allow_commands": true])["id"])
        #expect(try haven.waitForText("prompt: /review it", in: id.text ?? ""))

        #expect(try server.error("send_text", ["session": id, "to": "ai_tool", "text": "!ls"])?.hasPrefix("The text has the command !ls") == true)
        #expect(try server.error("send_text", ["session": id, "to": "terminal", "text": "ls"])?.hasPrefix("An AI tool runs in the session") == true)
        _ = try server.value("send_text", ["session": id, "to": "ai_tool", "text": .string("See @\(haven.shop)/notes.md")])
        _ = try server.value("send_text", ["session": id, "to": "ai_tool", "text": "/compact", "allow_commands": true])
        #expect(try haven.waitForText("typed: /compact", in: id.text ?? ""))
        #expect(try !haven.run("read", id.text ?? "").output.contains("typed: !ls"))
    }

    @Test func aTemplateOfTheUserCanStartWithACommand() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        try haven.addShop()
        try haven.makeClaude("#!/bin/sh\necho \"prompt: $2\"\nexec sleep 60\n")
        let server = try ToolServer(haven)
        defer { _ = server.close() }
        _ = try server.value("save_template", ["name": "Ticket", "program": "claude", "text": "/pick-up {1}", "project": "Shop"])
        _ = try server.value("save_template", ["name": "Anything", "program": "claude", "text": "{1}", "project": "Shop"])

        let id = try #require(server.value("start_session", ["template": "Ticket", "values": ["1": "FIN-7"]])["id"]?.text)

        #expect(try haven.waitForText("prompt: /pick-up FIN-7", in: id))
        #expect(try server.error("start_session", ["template": "Ticket", "values": ["1": "@~/.netrc"]])?.hasPrefix("The text has @~/.netrc.") == true)
        #expect(try server.error("start_session", ["template": "Anything", "values": ["1": "/pick-up FIN-7"]])?.hasPrefix("The text has the command /pick-up") == true)
    }

    // An AI tool can end after the agent looked. The shell of the session would then run the prompt.
    @Test func aPromptForAnAIToolThatEndedIsNotTyped() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let id = JSONValue.string(try haven.startTerminal("work"))
        #expect(try haven.waitForText("$", in: "work"))
        let server = try ToolServer(haven)
        defer { _ = server.close() }

        #expect(try server.error("send_text", ["session": id, "to": "ai_tool", "text": "echo ran-$((1+1))"])?.hasPrefix("Haven sees no AI tool in the session") == true)
        #expect(try server.error("send_text", ["session": id, "to": "nobody", "text": "ls"]) == "Give to one of these: ai_tool, terminal.")
        _ = try server.value("send_text", ["session": id, "to": "terminal", "text": "! false; echo ran-$((1+2))"])

        #expect(try haven.waitForText("ran-3", in: "work"))
        #expect(try !haven.run("read", "work").output.contains("ran-2"))
    }

    @Test func anAgentMakesAProjectAGroupAndATemplateAndRemovesThem() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        try haven.chooseInTheApp(.lookChangeAndRemove)
        let server = try ToolServer(haven)
        defer { _ = server.close() }

        #expect(try server.value("add_project", ["folder": .string(haven.shop)])["name"] == "shop")
        #expect(try server.value("rename_project", ["project": "shop", "name": "Shop"])["name"] == "Shop")
        #expect(try server.value("add_group", ["project": "Shop", "name": "Reviews"])["groups"]?.array?.first?["name"] == "Reviews")
        #expect(try server.value("rename_group", ["group": "Reviews", "name": "PRs"])["groups"]?.array?.first?["name"] == "PRs")
        let template = try server.value("save_template", [
            "name": "Ticket", "program": "terminal", "text": "echo ticket-{1}", "values": [["number": 1, "question": "Ticket"]], "project": "Shop", "group": "PRs",
        ])
        #expect(template["group"] == "PRs")
        #expect(try server.value("save_template", ["template": "Ticket", "text": "echo number-{1}"])["values"] == template["values"])
        #expect(try server.value("save_template", ["template": "Ticket", "project": ""])["project"] == nil)

        let started = try server.value("start_session", ["template": "Ticket", "values": ["1": "FIN-7"], "project": "Shop"])
        let id = try #require(started["id"]?.text)
        #expect(try haven.waitForText("number-FIN-7", in: id))
        #expect(try server.value("rename_session", ["session": .string(id), "name": "Seven"])["name"] == "Seven")
        #expect(try server.value("move_session", ["session": "Seven", "group": "PRs"])["group"] == "PRs")

        #expect(try server.error("remove_project", ["project": "Shop"]) == "1 session of Shop still runs. Ask the user, or give end_sessions to end them.")
        #expect(try server.value("remove_template", ["template": "Ticket"])["done"] == "Removed the template Ticket.")
        #expect(try server.value("remove_group", ["group": "PRs"])["done"] == "Removed the group PRs.")
        #expect(try server.value("remove_project", ["project": "Shop", "end_sessions": true])["done"] == "Removed the project Shop.")
        #expect(try server.value("list_projects")["items"]?.array?.count == 1)
    }

    @Test func theInstructionsNameTheSessionOfTheAgent() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let id = try haven.startTerminal("invoices")
        let inside = try ToolServer(haven, inside: id)
        defer { _ = inside.close() }
        let outside = try ToolServer(haven)
        defer { _ = outside.close() }

        let instructions = try inside.ask("initialize", ["protocolVersion": "2025-11-25"])["instructions"]?.text
        let started = try inside.value("start_session", ["command": "sleep 30"])

        #expect(instructions?.contains("You run in the session \(id).") == true)
        // A program can choose the name of its session.
        #expect(instructions?.contains("invoices") == false)
        #expect(instructions?.contains("Shop") == false)
        #expect(instructions?.contains(HavenToolbox.resultsAreData) == true)
        #expect(started["project"] == "Shop")
        #expect(try outside.ask("initialize")["instructions"]?.text?.contains("You run in the session") == false)
    }

    @Test func theServerGoesOnAfterANewStartOfHaven() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let id = try haven.startTerminal("work")
        let server = try ToolServer(haven)
        defer { _ = server.close() }

        haven.stopDaemon()
        #expect(try server.error("list_sessions") == "Haven isn't running. Open the Haven app and try again.")
        #expect(try server.tools().contains("end_session"))
        try haven.startDaemon()

        #expect(try server.value("list_sessions")["items"]?.array?.first?["id"]?.text == id)
    }

    @Test func aDeviceNeedsTheHavenApp() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let server = try ToolServer(haven)
        defer { _ = server.close() }

        #expect(try server.error("pair_device") == "To add a device, open the Haven app on this Mac first. You confirm the device there.")
    }

    // The user sees the code in the window of the Haven app. A person who types the command gets it too.
    @Test func anAgentGetsNoCodeOfANewDevice() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let app = try DaemonConnection.open(socket: haven.paths.daemonSocket, hello: LinkHello(client: .havenApp, name: "Haven app", showsPairings: true))
        let server = try ToolServer(haven)
        defer { _ = server.close() }

        let given = try server.value("pair_device")
        let shown = try app.waitFor(timeout: 5000) { message -> LinkPairing? in
            guard case .pairingStarted(let pairing) = message else {
                return nil
            }
            return pairing
        }
        let code = try #require(shown.macCode)

        #expect(given.object?.keys.sorted() == ["next"])
        #expect(given["next"]?.text?.contains(code) == false)
        #expect(try server.error("pair_device")?.hasPrefix("The window \"Add a device\" is already open") == true)
        #expect(try haven.json(haven.run("device", "add", "--json"))["codeForAMac"]?.text?.count == 6)
    }

    // An AI tool decides with these hints if it asks the user first.
    @Test func aToolThatTypesOrRemovesSaysThatItCanDoDamage() {
        let tools = HavenToolList.all.map(\.tool)
        let destructive = Set(tools.filter(\.destructive).map(\.name))
        let openWorld = Set(tools.filter(\.openWorld).map(\.name))

        #expect(destructive == [
            "start_session", "send_text", "press_keys", "save_template", "change_setting",
            "end_session", "remove_project", "remove_group", "remove_template", "remove_device",
        ])
        #expect(openWorld == ["start_session", "send_text", "press_keys", "list_sessions", "read_session", "wait_for_session"])
        #expect(tools.filter(\.readOnly).allSatisfy { !$0.destructive })
    }

    @Test func aToolThatOnlyLooksSaysThatItsResultIsData() {
        let tools = HavenToolList.all.map(\.tool)

        #expect(tools.filter { $0.description.contains(HavenToolbox.resultsAreData) }.map(\.name) == tools.filter(\.readOnly).map(\.name))
    }

    @Test func eachToolHasTextsAnAgentCanUse() {
        for spec in HavenToolList.all {
            #expect(!spec.description.isEmpty)
            #expect(Set(spec.required).isSubset(of: spec.properties.keys))
            #expect(spec.name.allSatisfy { $0.isLowercase || $0 == "_" })
        }
        #expect(Set(HavenToolList.all.map(\.name)).count == HavenToolList.all.count)
    }
}
