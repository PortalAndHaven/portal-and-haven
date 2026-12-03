import Foundation
import Testing
@testable import HavenCore

struct SessionIDTests {
    @Test func aRandomIdIsValid() {
        let id = SessionID.random()

        #expect(SessionID(id.rawValue) == id)
        #expect(id.rawValue.count == SessionID.length)
    }

    @Test func twoRandomIdsDiffer() {
        #expect(SessionID.random() != SessionID.random())
    }

    @Test(arguments: ["", "short", "toolongid9", "UPPERCAS", "with spa", "../../ab", "abcd0123"])
    func aBadTextIsNotAnId(text: String) {
        #expect(SessionID(text) == nil)
    }

    @Test func anIdSurvivesJSON() throws {
        let id = SessionID.random()

        let decoded = try JSONDecoder().decode(SessionID.self, from: JSONEncoder().encode(id))

        #expect(decoded == id)
    }

    @Test(arguments: ["ticket-123", "my_session.2", "a"])
    func aGoodNameIsValid(name: String) {
        #expect(SessionName.isValid(name))
    }

    @Test(arguments: ["", "with space", "slash/name", "émoji", String(repeating: "a", count: 65)])
    func aBadNameIsNotValid(name: String) {
        #expect(!SessionName.isValid(name))
    }
}
