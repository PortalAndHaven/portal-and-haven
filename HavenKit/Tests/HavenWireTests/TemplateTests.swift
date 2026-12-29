import Foundation
import Testing
@testable import HavenLink

struct TemplateTests {
    private func template(text: String, variables: [TemplateVariable] = []) -> Template {
        Template(name: "Pick up Jira ticket", icon: "ticket", program: .claudeCode, text: text, variables: variables)
    }

    // MARK: - The marks in a text

    @Test func aTextGivesItsPartsInOrder() {
        let parts = TemplateText.parts(of: "Hotfix FCT-{1}: {2}\nDeploy to {3}.")

        #expect(parts == [.text("Hotfix FCT-"), .mark(1), .text(": "), .mark(2), .text("\nDeploy to "), .mark(3), .text(".")])
    }

    @Test func aTextWithoutAMarkIsOnePart() {
        #expect(TemplateText.parts(of: "npm run dev") == [.text("npm run dev")])
        #expect(TemplateText.parts(of: "").isEmpty)
    }

    @Test(arguments: ["{0}", "{21}", "{01}", "{a}", "{}", "{1", "1}", "{ 1 }", "{-1}", "{123}"])
    func bracesWithoutANumberOfAVariableArePlainText(text: String) {
        #expect(TemplateText.parts(of: text) == [.text(text)])
        #expect(TemplateText.numbers(in: text).isEmpty)
    }

    @Test func aMarkInsideOtherBracesIsStillAMark() {
        #expect(TemplateText.parts(of: "echo ${HOME} {{2}}") == [.text("echo ${HOME} {"), .mark(2), .text("}")])
    }

    @Test func theNumbersOfATextAreEachOneTimeFromLowToHigh() {
        #expect(TemplateText.numbers(in: "{3} {1} {3} {20} {1}") == [1, 3, 20])
    }

    @Test func eachMarkGetsItsValue() {
        let text = TemplateText.filled("Hotfix FCT-{1}: {2}\nDeploy to {3} after tests. See FCT-{1}.", with: [1: "512", 2: "Payment page is blank", 3: "staging"])

        #expect(text == "Hotfix FCT-512: Payment page is blank\nDeploy to staging after tests. See FCT-512.")
    }

    @Test func aValueWithAMarkInItStaysAsTheUserTypedIt() {
        #expect(TemplateText.filled("{1} and {2}", with: [1: "{2}", 2: "two"]) == "{2} and two")
    }

    @Test func aMarkWithoutAValueStays() {
        #expect(TemplateText.filled("/review-pr {1}", with: [:]) == "/review-pr {1}")
    }

    @Test func aWriteOfTheEditorWithNewCharactersIsATextOfTheUser() {
        #expect(TemplateText.typed(written: "/jira-auto {", inAnEditorWith: "/jira-auto ") == "/jira-auto {")
        #expect(TemplateText.typed(written: "", inAnEditorWith: "a") == "")
    }

    // The editor of the system writes each change two times, and it writes when the cursor
    // moves. A different device can give the template a new text in the same moment. The text
    // that the editor had already is then no text of the user, and it must not go to Haven.
    @Test func aWriteOfTheEditorWithTheCharactersThatItHadIsNoTextOfTheUser() {
        #expect(TemplateText.typed(written: "/jira-auto {}", inAnEditorWith: "/jira-auto {}") == nil)
        #expect(TemplateText.typed(written: "", inAnEditorWith: "") == nil)
    }

    @Test func aCleanedTextHasOneKindOfLineEndAndNoControlCharacter() {
        #expect(TemplateText.cleaned("one\r\ntwo\rthree\n\tfour\u{1B}[201~\u{03}\u{7F}\u{85}") == "one\ntwo\nthree\n\tfour[201~")
    }

    // MARK: - A template as Haven stores it

    @Test func theVariablesOfACleanedTemplateFollowTheText() throws {
        let stored = try template(
            text: "/jira-auto FCT-{1} {3}",
            variables: [
                TemplateVariable(number: 1, question: "  Ticket number ", kind: .number),
                TemplateVariable(number: 2, question: "Gone from the text", kind: .text),
            ]
        ).cleaned()

        #expect(stored.variables == [
            TemplateVariable(number: 1, question: "Ticket number", kind: .number),
            TemplateVariable(number: 3, question: "Value 3", kind: .text),
        ])
    }

    @Test func aCleanedTemplateHasANameWithoutTheSpacesAroundIt() throws {
        var template = template(text: "")
        template.name = "  Review PR \n"

        #expect(try template.cleaned().name == "Review PR")
    }

    @Test func aTemplateNeedsAName() {
        var template = template(text: "x")
        template.name = "   "

        #expect(throws: TemplateError.emptyName) {
            try template.cleaned()
        }
    }

    @Test(arguments: ["", "   ", " \n\t "])
    func aNameOfOnlySpacesIsNoName(name: String) {
        var template = template(text: "x")
        template.name = name

        #expect(!template.hasAName)
    }

    @Test func aNewTemplateWithNoNameIsNotSaved() {
        var template = template(text: "npm test")
        template.name = "  "

        #expect(template.withAName(or: nil) == nil)
        #expect(template.withAName(or: "") == nil)
        #expect(template.withAName(or: " ") == nil)
    }

    @Test func aTemplateWithNoNameKeepsTheNameThatItHadAndItsOtherChanges() {
        var template = template(text: "npm test")
        template.name = ""

        let saved = template.withAName(or: "Run the tests")

        #expect(saved?.name == "Run the tests")
        #expect(saved?.text == "npm test")
        #expect(saved?.id == template.id)
    }

    @Test func aTemplateWithANameIsSavedAsTheUserLeftIt() {
        var template = template(text: "npm test")
        template.name = "Test "

        #expect(template.withAName(or: "Run the tests") == template)
        #expect(template.withAName(or: nil) == template)
    }

    @Test func aNameThatIsTooLongIsCut() throws {
        var template = template(text: "x")
        template.name = String(repeating: "a", count: Template.longestName + 5)

        #expect(try template.cleaned().name.count == Template.longestName)
    }

    @Test(arguments: [nil, "", "../codex", "a b", String(repeating: "a", count: 65)])
    func aTemplateForAnotherProgramNeedsTheIdOfAnAITool(tool: String?) {
        var template = template(text: "x")
        template.program = .other
        template.tool = tool

        #expect(throws: TemplateError.unknownProgram) {
            try template.cleaned()
        }
    }

    @Test func onlyATemplateForAnotherProgramKeepsItsTool() throws {
        var forCodex = template(text: "x")
        forCodex.program = .other
        forCodex.tool = "codex"
        var forClaudeCode = forCodex
        forClaudeCode.program = .claudeCode

        #expect(try forCodex.cleaned().tool == "codex")
        #expect(try forClaudeCode.cleaned().tool == nil)
    }

    @Test func theProgramOfATemplateHasTheNameThatItsHavenGives() {
        let tools = [AITool(id: "codex", name: "Codex")]
        let forCodex = Template(name: "Review", program: .other, tool: "codex")

        #expect(forCodex.programName(with: tools) == "Codex")
        #expect(forCodex.programName(with: nil) == "codex")
        #expect(Template(name: "Fix", program: .claudeCode).programName(with: tools) == "Claude Code")
        #expect(Template(name: "Shell", program: .terminal).programName(with: nil) == "Terminal")
    }

    // An app of an older version knows only the three programs.
    @Test func aTemplateForAnAIToolHasAProgramThatAnOlderAppCanRead() throws {
        let sent = try JSONEncoder().encode(TemplateList(templates: [Template(name: "Review", program: .other, tool: "codex")], tools: [AITool(id: "codex", name: "Codex")]))
        let fields = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        let template = try #require((fields["templates"] as? [[String: Any]])?.first)

        #expect(template["program"] as? String == "other")
        #expect(template["tool"] as? String == "codex")
    }

    @Test func aListOfAnOlderHavenHasNoTools() throws {
        let list = try JSONDecoder().decode(TemplateList.self, from: Data("{\"templates\":[],\"order\":\"by_name\"}".utf8))

        #expect(list.tools == nil)
    }

    @Test func aTextThatIsTooLongIsRefusedAndNotCut() {
        let template = template(text: String(repeating: "a", count: Template.longestText + 1))

        #expect(throws: TemplateError.textTooLong) {
            try template.cleaned()
        }
    }

    @Test(arguments: ["Wrench", "a b", "../x", "", String(repeating: "a", count: Template.longestIconName + 1)])
    func anIconNameThatIsNoNameOfAnIconIsEmpty(icon: String) throws {
        var template = template(text: "x")
        template.icon = icon

        #expect(try template.cleaned().icon == "")
    }

    @Test func theChoicesOfAVariableAreCleaned() throws {
        let stored = try template(
            text: "{1}",
            variables: [TemplateVariable(number: 1, question: "Environment", kind: .choice, choices: [" staging ", "", "production", "staging", "a\nb"])]
        ).cleaned()

        #expect(stored.variables[0].choices == ["staging", "production", "a b"])
    }

    @Test func aVariableKeepsItsChoicesWhenItsKindChanges() throws {
        let stored = try template(
            text: "{1}",
            variables: [TemplateVariable(number: 1, question: "Environment", kind: .text, choices: ["staging"])]
        ).cleaned()

        #expect(stored.variables[0].choices == ["staging"])
        #expect(stored.variables[0].kind == .text)
    }

    // MARK: - The values

    @Test func aNumberTakesOnlyDigits() {
        let variable = TemplateVariable(number: 1, question: "Number", kind: .number)

        #expect(variable.accepts("415"))
        #expect(!variable.accepts(""))
        #expect(!variable.accepts("41a"))
        #expect(!variable.accepts("-4"))
        #expect(!variable.accepts("4 1"))
    }

    @Test func aTextMustHaveMoreThanSpaces() {
        let variable = TemplateVariable(number: 1, question: "What is broken?", kind: .text)

        #expect(variable.accepts("Payment page shows a blank screen"))
        #expect(!variable.accepts(""))
        #expect(!variable.accepts("   "))
        #expect(!variable.accepts(String(repeating: "a", count: TemplateVariable.longestValue + 1)))
    }

    @Test func aChoiceTakesOnlyOneOfItsChoicesAndStartsWithTheFirst() {
        let variable = TemplateVariable(number: 1, question: "Environment", kind: .choice, choices: ["staging", "production"])

        #expect(variable.firstValue == "staging")
        #expect(variable.accepts("production"))
        #expect(!variable.accepts("test"))
    }

    @Test func aChoiceWithoutAChoiceAsksForAText() {
        let variable = TemplateVariable(number: 1, question: "Environment", kind: .choice)

        #expect(!variable.asksForAChoice)
        #expect(variable.firstValue == "")
        #expect(variable.accepts("staging"))
    }

    @Test func aTemplateAcceptsTheValuesWhenEachVariableHasOne() throws {
        let template = try template(text: "{1} {2}", variables: [TemplateVariable(number: 1, kind: .number)]).cleaned()

        #expect(template.accepts([1: "5", 2: "five"]))
        #expect(!template.accepts([1: "5"]))
        #expect(!template.accepts([1: "five", 2: "five"]))
        #expect(template.text(with: [1: "5", 2: "five"]) == "5 five")
    }

    // MARK: - The list

    @Test func theListSortsByNameOrKeepsTheOrderOfTheUser() {
        let review = Template(name: "review PR", program: .claudeCode)
        let hotfix = Template(name: "Hotfix release", program: .claudeCode)
        let ticket10 = Template(name: "Ticket 10", program: .terminal)
        let ticket9 = Template(name: "Ticket 9", program: .terminal)
        var list = TemplateList(templates: [review, ticket10, hotfix, ticket9])

        #expect(list.sorted.map(\.name) == ["Hotfix release", "review PR", "Ticket 9", "Ticket 10"])
        list.order = .byHand
        #expect(list.sorted.map(\.name) == ["review PR", "Ticket 10", "Hotfix release", "Ticket 9"])
    }

    @Test func aSavedTemplateReplacesTheTemplateWithItsIdOrComesLast() throws {
        var list = TemplateList()
        var first = Template(name: "First", program: .terminal)
        let second = Template(name: "Second", program: .terminal)

        try list.save(first)
        try list.save(second)
        first.name = "First with a new name"
        try list.save(first)

        #expect(list.templates.map(\.name) == ["First with a new name", "Second"])
    }

    @Test func theListTakesNoMoreThanItsLimit() throws {
        var list = TemplateList()
        for number in 1...TemplateList.mostTemplates {
            try list.save(Template(name: "Template \(number)", program: .terminal))
        }
        let known = list.templates[0]

        #expect(throws: TemplateError.tooManyTemplates) {
            try list.save(Template(name: "One more", program: .terminal))
        }
        try list.save(known)
        #expect(list.templates.count == TemplateList.mostTemplates)
    }

    @Test func theOrderOfTheUserPutsTheGivenTemplatesFirst() {
        let templates = ["a", "b", "c", "d"].map { Template(name: $0, program: .terminal) }
        var list = TemplateList(templates: templates)

        list.put(first: [templates[2].id, UUID(), templates[0].id, templates[2].id])

        #expect(list.templates.map(\.name) == ["c", "a", "b", "d"])
    }

    @Test func aRemovedProjectIsNoFixedProjectAnymore() {
        let project = UUID()
        let other = UUID()
        var list = TemplateList(templates: [
            Template(name: "a", program: .terminal, project: project),
            Template(name: "b", program: .terminal, project: other),
        ])

        list.forgetProject(project)

        #expect(list.templates.map(\.project) == [nil, other])
    }

    @Test func aListOfBeforeAPartStillDecodes() throws {
        let list = try JSONDecoder().decode(TemplateList.self, from: Data(#"{"templates":[{"id":"8A6F0C5E-4B7B-4C59-9B5E-0C0E4F1C2D3E","name":"a","icon":"","program":"terminal","text":"","variables":[]}],"order":"by_name"}"#.utf8))

        #expect(list.templates.first?.project == nil)
    }
}
