// The environment variables of Haven.
package enum HavenVariable {
    // Another folder than ~/.haven or ~/.haven-dev for the sockets and the logs. A test uses it to stay away from the real sessions.
    package static let home = "HAVEN_HOME"
    // The id of the session that a program runs in. The keeper sets it for the program.
    package static let session = "HAVEN_SESSION"
    // The path of haven-keeper, when it is not next to haven.
    package static let keeper = "HAVEN_KEEPER"
    // The descriptor on which a new keeper reports "ready" or the reason of a failed start.
    package static let statusDescriptor = "HAVEN_STATUS_FD"
}
