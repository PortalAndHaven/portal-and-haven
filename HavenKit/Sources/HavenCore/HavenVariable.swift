package enum HavenVariable {
    // The value of a variable for a test or for a look at the drawings. Only a debug build uses these:
    // `home`, `keeper`, `adapters`, `listen` and `samplePower`.
    package static func ofATest(_ name: String, in environment: [String: String]) -> String? {
        #if DEBUG
        guard let value = environment[name], !value.isEmpty else {
            return nil
        }
        return value
        #else
        return nil
        #endif
    }

    // Another folder than ~/.haven or ~/.haven-dev for the sockets and the logs. A test uses it to stay away from the real sessions.
    package static let home = "HAVEN_HOME"
    // The id of the session that a program runs in. The keeper sets it for the program.
    package static let session = "HAVEN_SESSION"
    // The full path of the haven tool of the Haven that runs the session. The keeper sets it for
    // the program. An extension of an AI tool calls it. Its report then goes to the Haven of the
    // session and not to a different Haven on the Mac.
    package static let tool = "HAVEN_TOOL"
    // The folder of a conversation of Claude Code that runs in the background. Claude Code sets it
    // for each program of such a conversation, see `CallingSession`.
    package static let jobOfClaudeCode = "CLAUDE_JOB_DIR"
    // The path of haven-keeper, when it is not next to haven.
    package static let keeper = "HAVEN_KEEPER"
    // The folder of the adapters, when the daemon is not in a Haven app. A test uses it.
    package static let adapters = "HAVEN_ADAPTERS"
    // One address and port on which the daemon listens for devices, for example 127.0.0.1:0. The
    // daemon then does not use the addresses of the settings. A test uses it to listen only on
    // the Mac itself. With port 0, macOS chooses a free port.
    package static let listen = "HAVEN_LISTEN"
    // A JSON file with the lid, the battery and the heat of a Mac. The daemon then does not read the
    // real Mac. A test uses it.
    package static let samplePower = "HAVEN_SAMPLE_POWER"
    // The descriptor on which a new keeper reports "ready" or the reason of a failed start.
    package static let statusDescriptor = "HAVEN_STATUS_FD"
    // The prompt with which an AI tool starts. The launcher gives it to the keeper, and the keeper only
    // to the command of the session. That command makes it an argument of the tool, see
    // `LoginShellCommand`.
    package static let prompt = "HAVEN_PROMPT"
}
