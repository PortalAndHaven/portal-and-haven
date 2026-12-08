// The text size of a terminal on this device.
struct TerminalTextSize: Equatable {
    // The choice of the user. Nil for the size of the config.
    var chosen: Float?
    // The size of a terminal without a choice of the user: the size of the config file, or the
    // size of the engine when the file has none. Nil until a terminal reported it.
    var ofTheConfig: Float?
}
