import Foundation

// The name that the user typed in the field of a row of the sidebar of Portal for the Mac. The row
// is of a session, a group or a project.
public enum TypedRowName {
    // The name to give to the row. Nil when the typed name changes nothing: an empty name, or the
    // name that the row showed. A name from the user stops a session from changing its own name,
    // so a field that the user only opened and left must send nothing.
    public static func nameToSave(typed: String, shown: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == shown ? nil : name
    }
}
