import Foundation
import HavenCore
import Testing
@testable import HavenAdapters

// The plugin of Antigravity CLI has only the MCP server of Haven. The terminal tells the states.
struct AntigravityCLIExtensionTests {
    private struct Copy {
        let folder: TestFolder

        init() throws {
            folder = try TestFolder()
            try ExtensionCopy(of: try Repository.adapter("antigravity-cli"), marks: .test).write(to: folder.url.appending(path: "copy", directoryHint: .isDirectory))
        }

        func json(_ file: String) throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: Data(folder.text(of: "copy/\(file)").utf8)) as? [String: Any])
        }
    }

    @Test func thePluginStartsTheToolOfItsHavenAsTheMCPServer() throws {
        let copy = try Copy()
        defer { copy.folder.remove() }

        let plugin = try copy.json("plugin.json")
        let servers = try #require(try copy.json("mcp_config.json")["mcpServers"] as? [String: [String: Any]])

        #expect(plugin["name"] as? String == "haven-test")
        #expect(Array(servers.keys) == ["haven-test"])
        #expect(servers["haven-test"]?["command"] as? String == ExtensionMarks.test.tool.path(percentEncoded: false))
        #expect(servers["haven-test"]?["args"] as? [String] == ["mcp"])
    }

    @Test func antigravityCLIStartsWithItsPromptAndOpensNoOldConversation() throws {
        let definition = try Repository.adapter("antigravity-cli").definition

        #expect(definition.program == "agy")
        #expect(definition.startWithAPrompt == "agy --prompt-interactive={prompt}")
        #expect(definition.continueCommand(forConversation: "1cf80466") == nil)
    }

    // Antigravity CLI 1.6.5 runs `/goal` and the skills of the user in its first prompt. It also does that
    // after a space, and for `/goal` in the middle of the text.
    @Test(arguments: [
        ("/goal make tea", "\u{200B}/goal make tea"),
        (" /goal make tea", " \u{200B}/goal make tea"),
        ("make tea /goal", "make tea \u{200B}/goal"),
        ("make tea\n/goal\t/plan", "make tea\n\u{200B}/goal\t\u{200B}/plan"),
        ("make\u{A0}/goal", "make\u{A0}\u{200B}/goal"),
        ("\u{FEFF}/goal", "\u{FEFF}\u{200B}/goal"),
        ("/\u{301}goal", "\u{200B}/\u{301}goal"),
    ])
    func aSlashCommandInThePromptIsPlainText(prompt: String, plain: String) throws {
        let definition = try Repository.adapter("antigravity-cli").definition

        #expect(Array(definition.promptWithoutSlashCommands(prompt).unicodeScalars) == Array(plain.unicodeScalars))
    }

    @Test(arguments: ["", "make tea", "Sources/App/main.swift and and/or", "https://example.com/goal", "\"/goal\" (/plan)"])
    func aPromptWithoutASlashCommandStaysTheSame(prompt: String) throws {
        let definition = try Repository.adapter("antigravity-cli").definition

        #expect(definition.promptWithoutSlashCommands(prompt) == prompt)
    }
}
