import HavenCore
import HavenLink

// The projects, the sessions and the templates of the drawings. The demo of Portal shows them, and
// a debug build shows them for a check of the look.
public enum SampleProjects {
    public struct Session: Sendable {
        public let id: SessionID
        public let name: String
        public var activity: SessionActivity?
        // What the session asks the user.
        public var text: String?
        public var program = SessionProgram.claudeCode
        public var exitCode: Int32?
        // True for the sessions of the group "PR Reviews".
        public var isInTheGroup = false

        fileprivate init(_ id: String, _ name: String, _ activity: SessionActivity? = nil, text: String? = nil, program: SessionProgram = .claudeCode, exitCode: Int32? = nil, isInTheGroup: Bool = false) {
            self.id = SessionID(id) ?? .random()
            self.name = name
            self.activity = activity
            self.text = text
            self.program = program
            self.exitCode = exitCode
            self.isInTheGroup = isInTheGroup
        }
    }

    public struct Project: Sendable {
        public let name: String
        public let sessions: [Session]
    }

    public static let groupName = "PR Reviews"

    public static let paymentRetry = "TT-412 payment retry"
    public static let checkoutTax = "NW-88 checkout tax"

    public static let all = [
        Project(name: "Acme Booking API", sessions: [
            Session("aaaaaaa2", "PR 228 refund flow", .working, isInTheGroup: true),
            Session("aaaaaaa3", "PR 231 retry logic", .done, isInTheGroup: true),
            Session("aaaaaaa4", paymentRetry, .needsInput, text: "Asks permission to run the database migration."),
            Session("aaaaaaa5", "TT-398 refund emails", .working),
        ]),
        Project(name: "Acme Admin Portal", sessions: [
            Session("bbbbbbb2", "TT-405 export filters", .working),
        ]),
        Project(name: "Northwind Webshop", sessions: [
            Session("ccccccc2", checkoutTax, .needsInput, text: "Asks which tax rate applies to Belgium."),
            Session("ccccccc3", "NW-91 product search", .done),
            Session("ccccccc4", "Shell", program: .terminal),
        ]),
        Project(name: "Bluefin Gateway", sessions: [
            Session("ddddddd2", "BL-17 rate limits", exitCode: 1),
        ]),
    ]

    public static let templates = [
        Template(
            name: "Hotfix release",
            icon: "wrench",
            program: .claudeCode,
            text: "Hotfix FCT-{1}: {2}\nDeploy to {3} after tests.",
            variables: [
                TemplateVariable(number: 1, question: "Ticket number", kind: .number),
                TemplateVariable(number: 2, question: "What is broken?", kind: .text),
                TemplateVariable(number: 3, question: "Environment", kind: .choice, choices: ["staging", "production"]),
            ]
        ),
        Template(
            name: "Pick up Jira ticket",
            icon: "ticket",
            program: .claudeCode,
            text: "/jira-auto FCT-{1}",
            variables: [TemplateVariable(number: 1, question: "Number", kind: .number)]
        ),
        Template(
            name: "Review PR",
            icon: "git-pull-request",
            program: .claudeCode,
            text: "/review-pr {1}",
            variables: [TemplateVariable(number: 1, question: "PR number", kind: .number)]
        ),
    ]
}
