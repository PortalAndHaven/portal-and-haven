import Foundation
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink

struct HavenStateTests {
    private func state() -> HavenState {
        HavenState(havenName: "Test Mac", homeFolder: "/Users/someone")
    }

    private func session(in project: UUID, folder: String = "/Users/someone") -> StoredSession {
        StoredSession(id: .random(), project: project, program: .terminal, command: [], folder: folder, startedAt: .now)
    }

    @Test func aNewStateHasTheProjectForTheHomeFolder() {
        let state = state()

        #expect(state.projects.count == 1)
        #expect(state.projects[0].name == "Home folder")
        #expect(state.projects[0].folder == "/Users/someone")
        #expect(state.projects[0].isHomeFolder)
        #expect(state.haven.name == "Test Mac")
    }

    @Test func aNewStateKeepsTheMacAwake() {
        #expect(state().settings == HavenSettings(awakeTime: .whileBusy, awakeWithLidClosed: false))
    }

    @Test func theHavenGetsANewNameWithoutTheSpacesAroundIt() throws {
        var state = state()
        let id = state.haven.id

        try state.renameHaven(to: "  Mac in the office \n")

        #expect(state.haven == HavenInfo(id: id, name: "Mac in the office"))
    }

    @Test func theHavenNeedsAName() {
        var state = state()

        #expect(throws: StateError.emptyHavenName) {
            try state.renameHaven(to: "   ")
        }
        #expect(state.haven.name == "Test Mac")
    }

    @Test func aNameOfTheHavenThatIsTooLongIsCut() throws {
        var state = state()

        try state.renameHaven(to: String(repeating: "a", count: HavenInfo.longestName + 10))

        #expect(state.haven.name == String(repeating: "a", count: HavenInfo.longestName))
    }

    @Test func aStateWithoutSettingsGetsTheSettingsOfANewHaven() throws {
        let stored = try JSONEncoder().encode(state())
        var fields = try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
        fields["settings"] = nil
        let withoutSettings = try JSONSerialization.data(withJSONObject: fields)

        let read = try JSONDecoder().decode(HavenState.self, from: withoutSettings)

        #expect(read.settings == HavenSettings())
        #expect(read.projects.map(\.name) == ["Home folder"])
    }

    @Test func aStateOfAnOlderVersionAcceptsPortalOnTheMac() throws {
        let stored = try JSONEncoder().encode(state())
        var fields = try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
        fields["blocksLocalPortal"] = nil
        let olderState = try JSONSerialization.data(withJSONObject: fields)

        let read = try JSONDecoder().decode(HavenState.self, from: olderState)

        #expect(!read.blocksLocalPortal)
    }

    @Test func theBlockOfPortalOnTheMacSurvivesTheFile() throws {
        var state = state()
        state.blocksLocalPortal = true

        let read = try JSONDecoder().decode(HavenState.self, from: try JSONEncoder().encode(state))

        #expect(read == state)
    }

    @Test func theSettingsSurviveTheFile() throws {
        var state = state()
        state.settings.awakeTime = .always
        state.settings.awakeWithLidClosed = true

        let read = try JSONDecoder().decode(HavenState.self, from: try JSONEncoder().encode(state))

        #expect(read == state)
    }

    @Test func aNewProjectGoesToTheEndOfTheList() throws {
        var state = state()

        let project = try state.addProject(name: "  Shop  ", folder: "/Users/someone/Code/shop/", folderExists: { _ in true })

        #expect(state.projects.last == project)
        #expect(project.name == "Shop")
        #expect(project.folder == "/Users/someone/Code/shop")
        #expect(!project.isHomeFolder)
    }

    @Test func aProjectNeedsANameAndAFolderThatExists() {
        var state = state()

        #expect(throws: StateError.emptyName) {
            try state.addProject(name: "   ", folder: "/Users/someone/Code", folderExists: { _ in true })
        }
        #expect(throws: StateError.folderNotFound("/Users/someone/Gone")) {
            try state.addProject(name: "Gone", folder: "/Users/someone/Gone", folderExists: { _ in false })
        }
    }

    @Test func eachFolderCanBeAProject() throws {
        var state = state()
        try state.addProject(name: "Code", folder: "/Users/someone/Code", folderExists: { _ in true })
        try state.addProject(name: "Shop", folder: "/Users/someone/Code/shop", folderExists: { _ in true })

        try state.addProject(name: "Shop reviews", folder: "/Users/someone/Code/shop/", folderExists: { _ in true })

        #expect(state.projects.map(\.name) == ["Home folder", "Code", "Shop", "Shop reviews"])
    }

    @Test func theFirstOfTwoProjectsWithTheSameFolderGetsASessionFromTheTool() throws {
        var state = state()
        try state.addProject(name: "Shop", folder: "/Users/someone/Code/shop", folderExists: { _ in true })
        try state.addProject(name: "Shop reviews", folder: "/Users/someone/Code/shop", folderExists: { _ in true })

        #expect(state.project(forFolder: "/Users/someone/Code/shop/app").name == "Shop")
    }

    @Test func aProjectGetsANewName() throws {
        var state = state()
        let project = try state.addProject(name: "Shop", folder: "/Users/someone/Code/shop", folderExists: { _ in true })

        try state.renameProject(project.id, to: "Web shop")

        #expect(state.projects.last?.name == "Web shop")
        #expect(throws: StateError.emptyName) {
            try state.renameProject(project.id, to: "")
        }
        #expect(throws: StateError.projectNotFound) {
            try state.renameProject(UUID(), to: "Other")
        }
    }

    @Test func theRemovalOfAProjectGivesItsSessions() throws {
        var state = state()
        let shop = try state.addProject(name: "Shop", folder: "/Users/someone/Code/shop", folderExists: { _ in true })
        let inShop = session(in: shop.id)
        state.addSession(inShop)
        state.addSession(session(in: state.homeFolderProject.id))

        let sessions = try state.removeProject(shop.id)

        #expect(sessions == [inShop])
        #expect(state.projects.count == 1)
    }

    @Test func theProjectForTheHomeFolderStays() {
        var state = state()
        let home = state.homeFolderProject

        #expect(throws: StateError.homeFolderStays) {
            _ = try state.removeProject(home.id)
        }
    }

    @Test(arguments: [
        ("/Users/someone/Code/shop", "Shop"),
        ("/Users/someone/Code/shop/app/Models", "Shop"),
        ("/Users/someone/Code/shop/packages/api", "Shop API"),
        ("/Users/someone/Code/shop-old", "Home folder"),
        ("/Users/someone/Documents", "Home folder"),
        ("/tmp", "Home folder"),
    ])
    func aSessionFromTheToolGoesToTheDeepestProjectThatHasItsFolder(folder: String, project: String) throws {
        var state = state()
        try state.addProject(name: "Shop", folder: "/Users/someone/Code/shop", folderExists: { _ in true })
        try state.addProject(name: "Shop API", folder: "/Users/someone/Code/shop/packages/api", folderExists: { _ in true })

        #expect(state.project(forFolder: folder).name == project)
    }

    @Test func aSessionChangesInItsPlace() throws {
        var state = state()
        let first = session(in: state.homeFolderProject.id)
        let second = session(in: state.homeFolderProject.id)
        state.addSession(first)
        state.addSession(second)

        try state.changeSession(first.id) { $0.setTitle("build") }

        #expect(state.sessions.map(\.id) == [first.id, second.id])
        #expect(state.sessions[0].name == "build")
        #expect(throws: StateError.sessionNotFound) {
            try state.changeSession(.random()) { $0.setTitle("other") }
        }
    }
}
