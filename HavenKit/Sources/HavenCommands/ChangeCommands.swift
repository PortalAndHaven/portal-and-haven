import ArgumentParser
import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire

struct RenameCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "rename", abstract: "Give a session a different name.")
    }

    @OptionGroup var target: SessionArgument
    @Argument(help: "The new name.") var name: String
    @OptionGroup var haven: HavenOption

    func run() throws {
        try Report.errors {
            let (reference, name) = (target.session, name)
            let id = try haven.work { work in
                let session = try work.session(reference)
                try await work.rename(session, to: name)
                return session.id
            }
            print("Renamed the session \(id) to \(name).")
        }
    }
}

struct MoveCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "move",
            abstract: "Move a session to a different project or group.",
            discussion: "With only --project, the session goes into that project without a group."
        )
    }

    @OptionGroup var target: SessionArgument
    @Option(name: [.customShort("p"), .long], help: "The name or the id of the project.") var project: String?
    @Option(name: [.customShort("g"), .long], help: "The name or the id of the group.") var group: String?
    @OptionGroup var haven: HavenOption

    func validate() throws {
        guard project != nil || group != nil else {
            throw ValidationError("Give --project, --group or both.")
        }
    }

    func run() throws {
        try Report.errors {
            let (reference, project, group) = (target.session, project, group)
            let session = try haven.work { work in
                let session = try work.session(reference)
                try await work.move(session, project: project, group: group)
                return SessionView(work.link.snapshot.session(session.id) ?? session, in: work.link.snapshot)
            }
            print("Moved the session \(session.label) to \(session.place ?? "its new place").")
        }
    }
}

// MARK: - Projects

struct ProjectsCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "projects", abstract: "Show the projects with their groups.")
    }

    @OptionGroup var output: JSONOption
    @OptionGroup var haven: HavenOption

    func run() throws {
        try Report.errors {
            let projects = try haven.work { work in work.link.snapshot.projects.map { ProjectView($0, in: work.link.snapshot) } }
            guard !output.json else {
                print(try Output.json(projects))
                return
            }
            let rows = projects.flatMap { project in
                [[project.name, String(project.sessions), project.folder]] + project.groups.map { ["  \($0.name)", String($0.sessions), ""] }
            }
            print(Output.table(header: ["PROJECT", "SESSIONS", "FOLDER"], rows: rows))
        }
    }
}

struct ProjectCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "project",
            abstract: "Add, rename and remove a project.",
            subcommands: [Add.self, Rename.self, Remove.self]
        )
    }

    struct Add: ParsableCommand {
        static var configuration: CommandConfiguration {
            CommandConfiguration(abstract: "Add a project. A new session of the project starts in its folder.")
        }

        @Argument(help: "The folder of the project.") var folder: String
        @Option(name: .shortAndLong, help: "The name of the project. The default is the name of the folder.") var name: String?
        @OptionGroup var haven: HavenOption

        func run() throws {
            try Report.errors {
                // The folder is on the Mac with Haven. Only a path on this Mac can start from here.
                let folder = haven.haven == nil ? FolderPath.complete(folder) : folder
                let name = name
                let project = try haven.work { try await $0.addProject(folder: folder, name: name) }
                print("Added the project \(project.name).")
            }
        }
    }

    struct Rename: ParsableCommand {
        static var configuration: CommandConfiguration {
            CommandConfiguration(abstract: "Give a project a different name.")
        }

        @Argument(help: "The name or the id of the project.") var project: String
        @Argument(help: "The new name.") var name: String
        @OptionGroup var haven: HavenOption

        func run() throws {
            try Report.errors {
                let (reference, name) = (project, name)
                let earlier = try haven.work { work in
                    let project = try Lookup.project(reference, in: work.link.snapshot)
                    try await work.rename(project, to: name)
                    return project.name
                }
                print("Renamed the project \(earlier) to \(name).")
            }
        }
    }

    struct Remove: ParsableCommand {
        static var configuration: CommandConfiguration {
            CommandConfiguration(abstract: "Remove a project from Haven. The folder stays.")
        }

        @Argument(help: "The name or the id of the project.") var project: String
        @Flag(name: .long, help: "End the sessions of the project that still run.") var endSessions = false
        @OptionGroup var haven: HavenOption

        func run() throws {
            try Report.errors {
                let (reference, endsSessions) = (project, endSessions)
                let name = try haven.work { work in
                    let project = try Lookup.project(reference, in: work.link.snapshot)
                    try await work.remove(project, endsSessions: endsSessions)
                    return project.name
                }
                print("Removed the project \(name).")
            }
        }
    }
}

enum FolderPath {
    static func complete(_ path: String) -> String {
        let current = URL(filePath: FileManager.default.currentDirectoryPath, directoryHint: .isDirectory)
        return URL(filePath: (path as NSString).expandingTildeInPath, relativeTo: current).standardizedFileURL.path(percentEncoded: false)
    }
}

// MARK: - Groups

struct GroupCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "group",
            abstract: "Add, rename and remove a group of a project.",
            subcommands: [Add.self, Rename.self, Remove.self]
        )
    }

    struct Add: ParsableCommand {
        static var configuration: CommandConfiguration {
            CommandConfiguration(abstract: "Add a group to a project.")
        }

        @Argument(help: "The name of the group.") var name: String
        @Option(name: [.customShort("p"), .long], help: "The name or the id of the project.") var project: String
        @OptionGroup var haven: HavenOption

        func run() throws {
            try Report.errors {
                let (reference, name) = (project, name)
                let project = try haven.work { work in
                    let project = try Lookup.project(reference, in: work.link.snapshot)
                    _ = try await work.addGroup(name, to: project)
                    return project.name
                }
                print("Added the group \(name) to \(project).")
            }
        }
    }

    struct Rename: ParsableCommand {
        static var configuration: CommandConfiguration {
            CommandConfiguration(abstract: "Give a group a different name.")
        }

        @Argument(help: "The name or the id of the group.") var group: String
        @Argument(help: "The new name.") var name: String
        @Option(name: [.customShort("p"), .long], help: "The project of the group. Only necessary when more projects have a group with this name.") var project: String?
        @OptionGroup var haven: HavenOption

        func run() throws {
            try Report.errors {
                let (reference, project, name) = (group, project, name)
                let earlier = try haven.work { work in
                    let group = try Lookup.group(reference, project: project, in: work.link.snapshot).group
                    try await work.rename(group, to: name)
                    return group.name
                }
                print("Renamed the group \(earlier) to \(name).")
            }
        }
    }

    struct Remove: ParsableCommand {
        static var configuration: CommandConfiguration {
            CommandConfiguration(abstract: "Remove a group. Its sessions stay in the project.")
        }

        @Argument(help: "The name or the id of the group.") var group: String
        @Option(name: [.customShort("p"), .long], help: "The project of the group. Only necessary when more projects have a group with this name.") var project: String?
        @Flag(name: .long, help: "End the sessions of the group.") var endSessions = false
        @OptionGroup var haven: HavenOption

        func run() throws {
            try Report.errors {
                let (reference, project, endsSessions) = (group, project, endSessions)
                let name = try haven.work { work in
                    let group = try Lookup.group(reference, project: project, in: work.link.snapshot).group
                    try await work.remove(group, endsSessions: endsSessions)
                    return group.name
                }
                print("Removed the group \(name).")
            }
        }
    }
}

// MARK: - Templates

struct TemplatesCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "templates", abstract: "Show the templates with their questions.")
    }

    @OptionGroup var output: JSONOption
    @OptionGroup var haven: HavenOption

    func run() throws {
        try Report.errors {
            let templates = try haven.work { work in (work.link.snapshot.templates?.sorted ?? []).map { TemplateView($0, in: work.link.snapshot) } }
            guard !output.json else {
                print(try Output.json(templates))
                return
            }
            guard !templates.isEmpty else {
                print("No templates yet. Add one with `haven template add` or in Portal.")
                return
            }
            print(templates.map(\.lines).joined(separator: "\n\n"))
        }
    }
}

extension TemplateView {
    var lines: String {
        let place = project.map { project in group.map { "\(project) › \($0)" } ?? project }
        let values = values.map { value in
            ("Value \(value.number)", Optional("\(value.question) (\(value.choices?.joined(separator: ", ") ?? value.kind))"))
        }
        return ([name] + [Output.lines([("Starts", program), ("Types", Output.short(text)), ("Project", place)] + values)]).joined(separator: "\n")
    }
}

struct TemplateCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "template",
            abstract: "Add, change and remove a template.",
            subcommands: [Add.self, Change.self, Remove.self]
        )
    }

    // A value of the text, such as `1=The ticket number`.
    struct NumberedText: ExpressibleByArgument, Sendable {
        var number: Int
        var text: String

        init?(argument: String) {
            guard let mark = argument.firstIndex(of: "="), let number = Int(argument[..<mark]) else {
                return nil
            }
            self.number = number
            text = String(argument[argument.index(after: mark)...])
        }
    }

    enum Program: String, ExpressibleByArgument, CaseIterable {
        case terminal
        case claude

        var program: SessionProgram {
            self == .claude ? .claudeCode : .terminal
        }
    }

    struct Parts: ParsableArguments {
        @Option(name: .long, help: "What the template starts.") var program: Program?
        @Option(name: .long, help: "What Haven types at the start. Use {1}, {2} and so on for a value that you give at the start.") var text: String?
        @Option(name: .long, help: ArgumentHelp("The question for a value, such as 1=\"Ticket number\". Repeat it for more values.", valueName: "number=question")) var question: [NumberedText] = []
        @Option(name: .long, help: ArgumentHelp("The choices for a value, such as 1=develop,main.", valueName: "number=choices")) var choices: [NumberedText] = []
        @Option(name: .long, help: ArgumentHelp("A value that takes only digits.", valueName: "number")) var digits: [Int] = []
        @Option(name: [.customShort("p"), .long], help: "The project in which the sessions start.") var project: String?
        @Option(name: [.customShort("g"), .long], help: "The group in which the sessions start.") var group: String?
        @Option(name: .long, help: "The icon in Portal: \(TemplateIcons.names.joined(separator: ", ")).") var icon: String?

        var change: TemplateChange {
            var change = TemplateChange(program: program?.program, text: text, icon: icon, project: project, group: group)
            for question in question {
                change.values[question.number, default: .init()].question = question.text
            }
            for number in digits {
                change.values[number, default: .init()].kind = .number
            }
            for choices in choices {
                change.values[choices.number, default: .init()].choices = choices.text.split(separator: ",").map(String.init)
            }
            return change
        }

        func validate() throws {
            if let icon, !TemplateIcons.names.contains(icon) {
                throw ValidationError("There is no icon \(icon).")
            }
        }
    }

    struct Add: ParsableCommand {
        static var configuration: CommandConfiguration {
            CommandConfiguration(
                abstract: "Add a template.",
                discussion: """
                Example:
                  haven template add "Pick up a ticket" --text "/jira-auto {1}" --question 1="Ticket" --project Shop
                """
            )
        }

        @Argument(help: "The name of the template.") var name: String
        @OptionGroup var parts: Parts
        @OptionGroup var haven: HavenOption

        func run() throws {
            try Report.errors {
                var change = parts.change
                change.name = name
                let template = try haven.work { [change] in try await $0.save(change, of: nil) }
                print("Added the template \(template.name).")
            }
        }
    }

    struct Change: ParsableCommand {
        static var configuration: CommandConfiguration {
            CommandConfiguration(abstract: "Change a template. What you don't give stays as it is.")
        }

        @Argument(help: "The name or the id of the template.") var template: String
        @Option(name: .long, help: "The new name.") var name: String?
        @OptionGroup var parts: Parts
        @Flag(name: .long, help: "Ask for the project at the start of each session.") var noProject = false
        @OptionGroup var haven: HavenOption

        func run() throws {
            try Report.errors {
                var change = parts.change
                change.name = name
                change.forgetsTheProject = noProject
                let reference = template
                let template = try haven.work { [change] work in
                    try await work.save(change, of: Lookup.template(reference, in: work.link.snapshot))
                }
                print("Changed the template \(template.name).")
            }
        }
    }

    struct Remove: ParsableCommand {
        static var configuration: CommandConfiguration {
            CommandConfiguration(abstract: "Remove a template.")
        }

        @Argument(help: "The name or the id of the template.") var template: String
        @OptionGroup var haven: HavenOption

        func run() throws {
            try Report.errors {
                let reference = template
                let name = try haven.work { work in
                    let template = try Lookup.template(reference, in: work.link.snapshot)
                    try await work.remove(template)
                    return template.name
                }
                print("Removed the template \(name).")
            }
        }
    }
}

// The icons that Portal knows for a template: the same names as `TemplateIcon` of Portal.
enum TemplateIcons {
    static let names = [
        "zap", "ticket", "wrench", "git-pull-request", "bug", "rocket", "flask-conical", "search", "book-open", "message-square", "database", "sparkles",
    ]
}

// MARK: - Havens and devices

struct HavensCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "havens", abstract: "Show the Havens that this Mac can use.")
    }

    @OptionGroup var output: JSONOption

    func run() throws {
        try Report.errors {
            let paths = HavenPaths.standard()
            let havens = try waitFor { try await Havens.all(paths: paths) }
            if output.json {
                print(try Output.json(havens.list))
            } else {
                print(Output.table(header: ["HAVEN", "MAC", "CONNECTED"], rows: havens.list.map { [$0.name, $0.isThisMac ? "this Mac" : "different Mac", $0.isConnected ? "yes" : "no"] }))
            }
            if let problem = havens.problem {
                Report.tell(problem)
            }
        }
    }
}

enum Havens {
    // `problem` tells why the list misses the Havens on a different Mac.
    static func all(paths: HavenPaths) async throws -> (list: [HavenView], problem: String?) {
        var list: [HavenView] = []
        var problem: String?
        do {
            let link = try await ToolLink.open(.thisMac, paths: paths)
            defer { link.close() }
            if let haven = link.snapshot.haven {
                list.append(HavenView(id: haven.id.uuidString, name: haven.name, isThisMac: true, isConnected: true))
            }
        } catch {
            problem = Report.text(of: error)
        }
        do {
            let others = try await onAThread { try PortalSocket.havens(at: paths.portalSocket) }
            list += others.map { HavenView(id: $0.id.uuidString, name: $0.name, isThisMac: false, isConnected: $0.isConnected) }
        } catch PortalSocketError.portalIsNotOpen where problem == nil {
            problem = "Portal isn't open on this Mac, so the Havens on a different Mac aren't in this list."
        } catch {
            problem = problem ?? Report.text(of: error)
        }
        return (list, problem)
    }
}

struct DeviceCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "device",
            abstract: "Show, add and remove the devices that can open the sessions of a Haven.",
            subcommands: [List.self, Add.self, Remove.self],
            defaultSubcommand: List.self
        )
    }

    struct List: ParsableCommand {
        static var configuration: CommandConfiguration {
            CommandConfiguration(abstract: "Show the devices.")
        }

        @OptionGroup var output: JSONOption
        @OptionGroup var haven: HavenOption

        func run() throws {
            try Report.errors {
                let devices = try haven.work { $0.devices }
                guard !output.json else {
                    print(try Output.json(devices))
                    return
                }
                guard !devices.isEmpty else {
                    print("No devices yet. Add one with `haven device add`.")
                    return
                }
                let rows = devices.map { device in
                    [device.name, device.kind, device.isConnected ? "connected" : device.lastSeen.map { SessionTable.age(of: $0, now: .now) } ?? "never"]
                }
                print(Output.table(header: ["DEVICE", "KIND", "LAST SEEN"], rows: rows))
            }
        }
    }

    struct Add: ParsableCommand {
        static var configuration: CommandConfiguration {
            CommandConfiguration(abstract: "Open \"Add a device\" in Haven. You confirm the new device there.")
        }

        @OptionGroup var output: JSONOption

        func run() throws {
            try Report.errors {
                let pairing = try waitFor { try await HavenWork.on(nil) { PairingView(try await $0.startPairing()) } }
                guard !output.json else {
                    print(try Output.json(pairing))
                    return
                }
                print("The window \"Add a device\" is open in Haven. In Portal on the new device, choose Add a Haven.")
                if let code = pairing.codeForAMac {
                    print("Then scan the QR code in that window with your iPhone or iPad. On a Mac, type the code \(code.prefix(3)) \(code.suffix(3)).")
                } else {
                    print("Then scan the QR code in that window with your iPhone or iPad.")
                }
                print("When your device shows up in the window, click Confirm there.")
            }
        }
    }

    struct Remove: ParsableCommand {
        static var configuration: CommandConfiguration {
            CommandConfiguration(abstract: "Remove a device. It can't open your sessions anymore.")
        }

        @Argument(help: "The name or the id of the device.") var device: String
        @OptionGroup var haven: HavenOption

        func run() throws {
            try Report.errors {
                let reference = device
                let name = try haven.work { work in
                    let device = try Lookup.device(reference, in: work.link.snapshot)
                    try await work.remove(device)
                    return device.name
                }
                print("Removed the device \(name).")
            }
        }
    }
}
