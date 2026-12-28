import Testing
@testable import HavenClient

struct ListedHavensTests {
    private func own(_ name: String, isOffline: Bool = false) -> ListedHavens<String>.Entry {
        .init(name, isOfAnotherPerson: false, isOffline: isOffline, isLoaded: !isOffline, hasSessions: false)
    }

    private func anna(isOffline: Bool = false, isLoaded: Bool = true, hasSessions: Bool = true) -> ListedHavens<String>.Entry {
        .init("Anna", isOfAnotherPerson: true, isOffline: isOffline, isLoaded: isLoaded, hasSessions: hasSessions)
    }

    @Test func aHavenOfADifferentPersonComesAfterTheHavensOfTheUser() {
        let havens = ListedHavens([anna(), own("Mac mini"), own("MacBook Pro", isOffline: true)])

        #expect(havens.own == ["Mac mini", "MacBook Pro"])
        #expect(havens.shared == ["Anna"])
        #expect(havens.all == ["Mac mini", "MacBook Pro", "Anna"])
        #expect(havens.sharingNothing.isEmpty)
    }

    @Test func aHavenThatSharesNothingOrIsOfflineIsNotInTheLists() {
        let sharesNothing = ListedHavens([own("Mac mini"), anna(hasSessions: false)])
        let isOffline = ListedHavens([own("Mac mini"), anna(isOffline: true)])

        #expect(sharesNothing.all == ["Mac mini"])
        #expect(isOffline.all == ["Mac mini"])
        #expect(!sharesNothing.hasMoreHavens)
        #expect(sharesNothing.sharingNothing.isEmpty)
        #expect(isOffline.sharingNothing.isEmpty)
    }

    @Test func oneHavenOfTheUserAndOneSharedSessionAreMoreHavens() {
        #expect(ListedHavens([own("Mac mini"), anna()]).hasMoreHavens)
        #expect(!ListedHavens([anna()]).hasMoreHavens)
    }

    @Test func aUserWithoutAHavenSeesThatNothingIsShared() {
        #expect(ListedHavens([anna(hasSessions: false)]).sharingNothing == ["Anna"])
        #expect(ListedHavens([anna(isOffline: true, isLoaded: false, hasSessions: false)]).sharingNothing == ["Anna"])
        #expect(ListedHavens([anna()]).sharingNothing.isEmpty)
    }

    @Test func aHavenThatStillConnectsCanShareASession() {
        let connects = anna(isLoaded: false, hasSessions: false)
        let sharesNothing = ListedHavens<String>.Entry("Ben", isOfAnotherPerson: true, isOffline: false, isLoaded: true, hasSessions: false)

        #expect(ListedHavens([connects]).sharingNothing.isEmpty)
        #expect(ListedHavens([connects, sharesNothing]).sharingNothing.isEmpty)
        #expect(ListedHavens([anna(hasSessions: false), sharesNothing]).sharingNothing == ["Anna", "Ben"])
    }

    @Test func noHavensGiveEmptyLists() {
        let havens = ListedHavens<String>([])

        #expect(havens.all.isEmpty)
        #expect(havens.sharingNothing.isEmpty)
    }
}
