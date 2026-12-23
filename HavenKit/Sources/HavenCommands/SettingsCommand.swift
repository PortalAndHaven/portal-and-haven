import ArgumentParser
import Foundation

struct SettingsCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "settings",
            abstract: "Show and change the settings of Haven and of Portal on this Mac.",
            discussion: """
            Examples:
              haven settings                       Show each setting with its value.
              haven settings keep-mac-awake        Show one setting.
              haven settings keep-mac-awake off    Change a setting.
            """
        )
    }

    @Argument(help: "The name of a setting.") var name: String?
    @Argument(help: "The new value.") var value: String?
    @OptionGroup var output: JSONOption
    @OptionGroup var haven: HavenOption

    func run() throws {
        try Report.errors {
            guard let name else {
                try show()
                return
            }
            guard let value else {
                try show(name)
                return
            }
            try haven.work { try await $0.change(name, to: value) }
            print("Changed \(name) to \(value).")
        }
    }

    private func show() throws {
        let settings = try haven.work { try await $0.settings() }
        if output.json {
            print(try Output.json(settings.list))
        } else {
            print(Output.table(header: ["SETTING", "VALUE", "ABOUT"], rows: settings.list.map { [$0.name, $0.value, $0.about] }))
        }
        if let problem = settings.problem {
            Report.tell(problem)
        }
    }

    private func show(_ name: String) throws {
        let settings = try haven.work { try await $0.settings() }
        guard let setting = settings.list.first(where: { $0.name == name }) else {
            throw CommandFailure(settings.problem.flatMap { PortalSetting(rawValue: name) == nil ? nil : $0 } ?? "There is no setting \(name). Run `haven settings` to see them.")
        }
        guard !output.json else {
            print(try Output.json(setting))
            return
        }
        print("\(setting.name): \(setting.value)")
        print(setting.about)
        if let options = setting.options {
            print("Options: \(options.joined(separator: ", "))")
        }
    }
}
