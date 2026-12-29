import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

// The setting "New session" of Portal for the Mac.
struct NewSessionChoiceTests {
    private let review = Template(name: "Review", program: .claudeCode, text: "/review")
    private let logs = Template(name: "Logs", program: .terminal, text: "tail -f app.log")
    private let ticket = Template(
        name: "Pick up Jira ticket",
        program: .claudeCode,
        text: "/jira-auto FCT-{1}",
        variables: [TemplateVariable(number: 1, question: "Number", kind: .number)]
    )

    private func choice(_ template: Template) -> NewSessionChoice {
        .ofTheUser(template.id, name: template.name)
    }

    @Test func theFixedTemplatesComeFirstAndThenTheTemplatesOfTheUser() {
        let offered = NewSessionChoice.offered(by: [TemplateList(templates: [review, logs])])

        #expect(offered == [.terminal, .claudeCode, choice(logs), choice(review)])
    }

    @Test func aTemplateWithAVariableIsNotOffered() {
        let offered = NewSessionChoice.offered(by: [TemplateList(templates: [ticket, review])])

        #expect(offered == [.terminal, .claudeCode, choice(review)])
    }

    @Test func templatesWithTheSameNameOnTwoHavensAreOneChoice() {
        let sameName = Template(name: "Review", program: .claudeCode, text: "/code-review")

        let offered = NewSessionChoice.offered(by: [TemplateList(templates: [review]), nil, TemplateList(templates: [sameName, logs])])

        #expect(offered == [.terminal, .claudeCode, choice(review), choice(logs)])
    }

    @Test func aTemplateOfTheUserWithTheNameOfAFixedTemplateIsAChoiceOfItsOwn() {
        let terminal = Template(name: "Terminal", program: .terminal, text: "htop")
        let havens = [TemplateList(templates: [terminal])]

        #expect(NewSessionChoice.offered(by: havens) == [.terminal, .claudeCode, choice(terminal)])
        #expect(choice(terminal).shown(for: havens) == choice(terminal))
    }

    @Test func theChoiceFindsTheSameTemplateAfterANewName() {
        var renamed = review
        renamed.name = "Review a PR"
        let havens = [TemplateList(templates: [renamed, logs])]

        #expect(choice(review).template(in: havens[0]) == renamed)
        #expect(choice(review).shown(for: havens) == choice(renamed))
    }

    @Test func theChoiceFindsTheTemplateWithTheSameNameOnADifferentHaven() {
        let sameName = Template(name: "Review", program: .claudeCode, text: "/code-review")

        #expect(choice(review).template(in: TemplateList(templates: [logs, sameName])) == sameName)
        #expect(choice(review).template(in: TemplateList(templates: [logs])) == nil)
        #expect(choice(review).template(in: nil) == nil)
    }

    @Test func aFixedTemplateHasNoTemplateOfTheUser() {
        let terminal = Template(name: "Terminal", program: .terminal, text: "htop")

        #expect(NewSessionChoice.terminal.template(in: TemplateList(templates: [terminal])) == nil)
        #expect(NewSessionChoice.claudeCode.shown(for: []) == .claudeCode)
    }

    @Test func aTemplateThatGotAVariableShowsAskEveryTime() {
        var asks = review
        asks.text = "/review {1}"
        asks.variables = [TemplateVariable(number: 1, question: "Number", kind: .number)]

        #expect(choice(review).shown(for: [TemplateList(templates: [asks])]) == nil)
    }

    @Test func aRemovedTemplateShowsAskEveryTime() {
        #expect(choice(review).shown(for: [TemplateList(templates: [logs])]) == nil)
    }

    @Test func aTemplateOfAHavenWithNoConnectionYetStaysTheChoice() {
        #expect(choice(review).shown(for: [TemplateList(templates: [logs]), nil]) == choice(review))
    }

    @Test func anAIToolOfTheHavensIsOneChoiceAfterTheTwoFixedTemplates() {
        let codex = AITool(id: "codex", name: "Codex")
        let antigravity = AITool(id: "antigravity-cli", name: "Antigravity CLI")
        let havens = [TemplateList(templates: [review], tools: [codex]), nil, TemplateList(tools: [codex, antigravity])]

        #expect(NewSessionChoice.offered(by: havens) == [.terminal, .claudeCode, .tool(codex), .tool(antigravity), choice(review)])
        #expect(NewSessionChoice.tool(codex).template(in: havens[0]) == nil)
    }

    @Test func anAIToolThatTheUserTurnedOffShowsAskEveryTime() {
        let codex = AITool(id: "codex", name: "Codex")

        #expect(NewSessionChoice.tool(codex).shown(for: [TemplateList(tools: [codex])]) == .tool(codex))
        #expect(NewSessionChoice.tool(codex).shown(for: [TemplateList()]) == nil)
        #expect(NewSessionChoice.tool(codex).shown(for: [TemplateList(), nil]) == .tool(codex))
    }

    @Test(arguments: [NewSessionChoice.terminal, .claudeCode, .tool(AITool(id: "codex", name: "Codex")), .ofTheUser(UUID(), name: "Review")])
    func theChoiceIsTheSameAfterAStartOfPortal(choice: NewSessionChoice) throws {
        let stored = try JSONEncoder().encode(choice)

        #expect(try JSONDecoder().decode(NewSessionChoice.self, from: stored) == choice)
    }
}

// The place of a session that starts with the chosen template.
struct PlaceOfATemplateTests {
    private typealias Place = NewTerminalPlace<String>

    private let reviews = ProjectGroup(id: UUID(), name: "PR Reviews")
    private let home = Project(id: UUID(), name: "Home folder", folder: "/Users/someone", isHomeFolder: true)
    private let shopID = UUID()

    private var snapshot: HavenSnapshot {
        let shop = Project(id: shopID, name: "Shop", folder: "/Users/someone/shop", groups: [reviews], sessionOrder: [])
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(projects: [home, shop], sessions: [])))
        return snapshot
    }

    private var next: Place {
        Place(haven: "this Mac", project: home.id, group: nil)
    }

    @Test func theFixedProjectAndGroupOfTheTemplateCount() {
        let template = Template(name: "Review", program: .claudeCode, text: "/review", project: shopID, group: reviews.id)

        #expect(next.place(of: template, in: snapshot) == Place(haven: "this Mac", project: shopID, group: reviews.id))
    }

    @Test func aFixedGroupThatIsGoneGivesTheProject() {
        let template = Template(name: "Review", program: .claudeCode, text: "/review", project: shopID, group: UUID())

        #expect(next.place(of: template, in: snapshot) == Place(haven: "this Mac", project: shopID, group: nil))
    }

    @Test func aTemplateWithNoProjectOrAProjectOfADifferentHavenChangesNothing() {
        let withNoProject = Template(name: "Review", program: .claudeCode, text: "/review")
        let ofADifferentHaven = Template(name: "Review", program: .claudeCode, text: "/review", project: UUID())

        #expect(next.place(of: withNoProject, in: snapshot) == next)
        #expect(next.place(of: ofADifferentHaven, in: snapshot) == next)
        #expect(next.place(of: nil, in: snapshot) == next)
    }
}
