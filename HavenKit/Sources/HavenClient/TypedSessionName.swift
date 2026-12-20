import Foundation

// The name that the user typed for a session in its row of the sidebar of Portal for the Mac.
public enum TypedSessionName {
    // The name to give to the session. Nil when the typed name changes nothing: an empty name, or
    // the name that the row showed. A name from the user stops the session from changing its own
    // name, so a field that the user only opened and left must send nothing.
    public static func nameToSave(typed: String, shown: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == shown ? nil : name
    }
}
