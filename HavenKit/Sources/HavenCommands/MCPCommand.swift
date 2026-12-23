import ArgumentParser
import Darwin
import Foundation
import HavenCore
import HavenMCP

struct MCPCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "mcp",
            abstract: "Run the MCP server of Haven, for an AI tool such as Claude Code.",
            discussion: """
            An AI tool starts this command itself and talks to it. To connect Claude Code, turn it on in \
            Haven's settings, under AI tools. A different AI tool can use this command as its MCP server. \
            "MCP access" in the same settings decides what the AI tools can do.
            """
        )
    }

    // Only the messages go to the standard output. One other line would break the connection.
    func run() throws {
        Signals.ignore(SIGPIPE)
        try waitFor {
            let output = StandardOutput()
            let server = MCPServer(
                handler: HavenToolbox(),
                name: HavenVariant.current.extensionName,
                title: HavenVariant.current.havenName,
                version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev",
                write: { await output.write($0) }
            )
            await server.serve(MCPInput.read(unread: MCPRestart.unreadInput()), restart: MCPRestart())
        }
    }
}

// A write fails when the agent closed the connection. The server then has nobody to answer.
private actor StandardOutput {
    func write(_ data: Data) {
        do {
            try FileHandle.standardOutput.write(contentsOf: data)
        } catch {
            exit(0)
        }
    }
}
