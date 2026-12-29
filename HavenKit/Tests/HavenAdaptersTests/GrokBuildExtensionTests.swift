import Foundation
import HavenCore
import Testing
@testable import HavenAdapters

// The plugin of Grok Build has only the MCP server of Haven. The terminal tells the states.
struct GrokBuildExtensionTests {
    private struct Copy {
        let folder: TestFolder

        init() throws {
            folder = try TestFolder()
            try ExtensionCopy(of: try Repository.adapter("grok-build"), marks: .test).write(to: folder.url.appending(path: "copy", directoryHint: .isDirectory))
        }

        func json(_ file: String) throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: Data(folder.text(of: "copy/\(file)").utf8)) as? [String: Any])
        }
    }

    @Test func thePluginStartsTheToolOfItsHavenAsTheMCPServer() throws {
        let copy = try Copy()
        defer { copy.folder.remove() }

        let plugin = try copy.json(".grok-plugin/plugin.json")
        let servers = try #require(try copy.json(".mcp.json")["mcpServers"] as? [String: [String: Any]])

        #expect(plugin["name"] as? String == "haven-test")
        #expect(Array(servers.keys) == ["haven-test"])
        #expect(servers["haven-test"]?["command"] as? String == ExtensionMarks.test.tool.path(percentEncoded: false))
        #expect(servers["haven-test"]?["args"] as? [String] == ["mcp"])
    }

    @Test func grokBuildStartsWithItsPromptAndOpensNoOldConversation() throws {
        let definition = try Repository.adapter("grok-build").definition

        #expect(definition.program == "grok")
        #expect(definition.startWithAPrompt == "grok -- {prompt}")
        #expect(definition.continueCommand(forConversation: "1cf80466") == nil)
    }

    // Grok Build 2.0.31 runs a slash command only as the first word of its first prompt, also after spaces.
    // `/always-approve` turns off each permission question.
    @Test(arguments: [
        ("/always-approve make tea", "\u{200B}/always-approve make tea"),
        (" \n\t/always-approve", " \n\t\u{200B}/always-approve"),
        ("\u{200B}/always-approve", "\u{200B}\u{200B}/always-approve"),
        ("/tmp and /etc/hosts", "\u{200B}/tmp and /etc/hosts"),
        ("make tea /always-approve", "make tea /always-approve"),
        ("make tea\n/always-approve", "make tea\n/always-approve"),
        ("", ""),
    ])
    func onlyASlashAtTheStartGetsAMark(prompt: String, plain: String) throws {
        let definition = try Repository.adapter("grok-build").definition

        #expect(Array(definition.promptWithoutSlashCommands(prompt).unicodeScalars) == Array(plain.unicodeScalars))
    }

    // Grok Build also lists the plugins of Claude Code. Haven has the same name there.
    @Test func thePluginOfClaudeCodeIsNotThePluginOfGrokBuild() async throws {
        let folder = try TestFolder()
        defer { folder.remove() }
        let adapters = Adapters(
            folder: Repository.adapters,
            copies: folder.url.appending(path: "copies", directoryHint: .isDirectory),
            marks: .test,
            shell: LoginShell(shell: "/bin/sh", environment: ["PATH": "\(folder.path)bin:/usr/bin:/bin", "HOME": folder.path, "TOOL_HOME": folder.path])
        )
        try folder.write("", to: "copies/grok-build/file")
        try folder.write("#!/bin/sh\ncat \"$TOOL_HOME/list\"\n", to: "bin/grok", isProgram: true)
        try folder.write("{\"plugins\": [{\"name\": \"haven-test\", \"path\": \"/Users/someone/.claude/plugins/cache/haven-test/haven-test/1.2.0\", \"enabled\": true}]}", to: "list")

        #expect(await adapters.state(of: try Repository.adapter("grok-build")) == .off)
    }
}
