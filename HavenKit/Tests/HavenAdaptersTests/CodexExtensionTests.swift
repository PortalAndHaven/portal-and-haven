import Foundation
import HavenCore
import Testing
@testable import HavenAdapters

// The plugin of Codex has only the MCP server of Haven. The terminal tells the states of Codex.
struct CodexExtensionTests {
    private struct Copy {
        let folder: TestFolder

        init() throws {
            folder = try TestFolder()
            try ExtensionCopy(of: try Repository.adapter("codex"), marks: .test).write(to: folder.url.appending(path: "copy", directoryHint: .isDirectory))
        }

        func json(_ file: String) throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: Data(folder.text(of: "copy/\(file)").utf8)) as? [String: Any])
        }
    }

    @Test func theMarketplaceHasThePluginInItsFolder() throws {
        let copy = try Copy()
        defer { copy.folder.remove() }

        let marketplace = try copy.json(".agents/plugins/marketplace.json")
        let plugins = try #require(marketplace["plugins"] as? [[String: Any]])
        let plugin = try copy.json("plugin/.codex-plugin/plugin.json")

        #expect(marketplace["name"] as? String == "haven-test")
        #expect(plugins.map { $0["name"] as? String } == ["haven-test"])
        #expect((plugins.first?["source"] as? [String: String])?["path"] == "./plugin")
        #expect(plugin["name"] as? String == "haven-test")
        #expect(plugin["mcpServers"] as? String == "./.mcp.json")
        #expect(plugin["hooks"] == nil)
    }

    @Test func thePluginStartsTheToolOfItsHavenAsTheMCPServer() throws {
        let copy = try Copy()
        defer { copy.folder.remove() }

        let servers = try #require(try copy.json("plugin/.mcp.json")["mcpServers"] as? [String: [String: Any]])

        #expect(Array(servers.keys) == ["haven-test"])
        #expect(servers["haven-test"]?["command"] as? String == ExtensionMarks.test.tool.path(percentEncoded: false))
        #expect(servers["haven-test"]?["args"] as? [String] == ["mcp"])
    }

    @Test func codexStartsWithItsPromptAndOpensNoOldConversation() throws {
        let definition = try Repository.adapter("codex").definition

        #expect(definition.program == "codex")
        #expect(definition.startWithAPrompt == "codex -- {prompt}")
        #expect(definition.continueCommand(forConversation: "1cf80466") == nil)
    }

    @Test func codexGetsAPromptWithASlashAsItIs() throws {
        #expect(try Repository.adapter("codex").definition.promptWithoutSlashCommands("/review the code") == "/review the code")
    }

    // Without the name of a marketplace, Codex first asks the servers of OpenAI, and that can take a minute.
    @Test func theCheckOnlyLooksAtTheMarketplaceOfHaven() throws {
        #expect(try Repository.adapter("codex").definition.check.contains("codex plugin list --marketplace {haven} --json"))
    }
}
