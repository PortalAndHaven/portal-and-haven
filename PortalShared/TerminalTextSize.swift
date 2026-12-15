struct TerminalTextSize: Equatable {
    // The choice of the user. Nil for the size of the config.
    var chosen: Float?
    // The size of a terminal without a choice of the user: the size of the config file, or the
    // size of the engine when the file has none. Nil until a terminal reported it.
    var ofTheConfig: Float?
}

// One item of "Text size" in the menu of a session.
enum TextSizeStep {
    case larger
    case smaller
    case reset

    // The action of the engine. The keys Cmd+Plus, Cmd+Minus and Cmd+0 of the Mac do the same.
    var engineAction: String {
        switch self {
        case .larger: "increase_font_size:1"
        case .smaller: "decrease_font_size:1"
        case .reset: "reset_font_size"
        }
    }
}

struct TextSizeRequest: Equatable {
    // A step of the menu of a session, or a size from the settings window of the Mac.
    enum Change: Equatable {
        case step(TextSizeStep)
        case size(Float)
    }

    let change: Change
    let number: Int
}
