import Testing
@testable import HavenCore

struct ListOrderTests {
    private func inOrder(_ list: [String], of ids: [String]) -> [String] {
        list.inOrder(of: ids, by: \.self)
    }

    @Test func theItemsGetTheOrderOfTheIDs() {
        #expect(inOrder(["a", "b", "c"], of: ["c", "a", "b"]) == ["c", "a", "b"])
    }

    @Test func anItemWithNoIDStaysAfterTheOthersInItsOwnOrder() {
        #expect(inOrder(["new", "a", "b", "newer"], of: ["b", "a"]) == ["b", "a", "new", "newer"])
        #expect(inOrder(["a", "b"], of: []) == ["a", "b"])
    }

    @Test func anIDWithNoItemOrASecondTimeDoesNothing() {
        #expect(inOrder(["a", "b"], of: ["gone", "b", "a", "b"]) == ["b", "a"])
    }

    @Test func anItemMovesBeforeADifferentItemOrToTheEnd() {
        let list = ["a", "b", "c"]

        #expect(list.moving("c", before: "a") == ["c", "a", "b"])
        #expect(list.moving("a", before: "c") == ["b", "a", "c"])
        #expect(list.moving("a", before: nil) == ["b", "c", "a"])
        #expect(list.moving("a", before: "gone") == ["b", "c", "a"])
    }

    @Test func aMoveOfAnItemBeforeItselfOrOfAnUnknownItemChangesNothing() {
        let list = ["a", "b"]

        #expect(list.moving("a", before: "a") == list)
        #expect(list.moving("gone", before: "a") == list)
    }
}
