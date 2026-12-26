import HavenLink
import SwiftUI

// A menu that updates only when its value changes.
//
// Each change in Haven updates the screens of Portal. SwiftUI then updates their menus too. For a menu
// that is open, iOS shows a new menu in its place, and a tap at that moment does nothing. With a busy
// session, no item with a submenu opens at all. The menu after a long press does not have this problem.
//
// The content must take what it shows from the value. When it reads the snapshot of a Haven itself,
// SwiftUI updates it at each change again. An action can read each model.
struct Steady<Value: Equatable, Content: View>: View {
    let value: Value
    @ViewBuilder let content: (Value) -> Content

    init(for value: Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.value = value
        self.content = content
    }

    var body: some View {
        Unchanged(value: value, content: content)
            .equatable()
    }
}

private struct Unchanged<Value: Equatable, Content: View>: View, @MainActor Equatable {
    let value: Value
    let content: (Value) -> Content

    static func == (before: Self, now: Self) -> Bool {
        before.value == now.value
    }

    var body: some View {
        content(value)
    }
}

// The value of a menu that chooses one of some options.
struct MenuChoice<Option: Equatable & Identifiable>: Equatable where Option.ID == UUID {
    let options: [Option]
    let chosen: UUID?

    var chosenOption: Option? {
        options.first { $0.id == chosen }
    }
}

struct MenuOption: Equatable, Identifiable {
    let id: UUID
    let name: String

    init(_ project: Project) {
        id = project.id
        name = project.name
    }

    init(_ group: ProjectGroup) {
        id = group.id
        name = group.name
    }
}
