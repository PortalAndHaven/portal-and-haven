import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire

extension PortalModel {
    // True for the Haven of a different person who shares no session with this user now.
    var sharesNothingWithThisUser: Bool {
        onlyLooks && knowsTheSessions && snapshot.sidebarSessions().isEmpty
    }

    // The sessions count only for the Haven of a different person. The views ask this many times.
    func listed<Haven>(as haven: Haven) -> ListedHavens<Haven>.Entry {
        .init(
            haven,
            isOfAnotherPerson: onlyLooks,
            isOffline: isOffline,
            isLoaded: snapshot.isLoaded,
            hasSessions: onlyLooks && !snapshot.sidebarSessions().isEmpty
        )
    }
}

// The sessions of this user that a different person can look at.
extension PortalModel {
    // A share with the person that it is for.
    struct ShownShare: Identifiable, Equatable {
        let share: SessionShare
        let person: Person

        var id: SessionShare.ID {
            share.id
        }
    }

    func shares(of session: SessionID) -> [ShownShare] {
        snapshot.sharing.shares(of: session).compactMap { share in
            snapshot.sharing.person(share.person).map { ShownShare(share: share, person: $0) }
        }
    }

    func isShared(_ session: SessionID) -> Bool {
        snapshot.sharing.shares.contains { $0.session == session }
    }

    // Haven takes a new share only at the Mac itself. A device can be stolen.
    func canShare(_ session: SessionSummary) -> Bool {
        !route.leadsToADifferentMac && takesChanges && snapshot.sharesSessions && !session.isEnded
    }

    func share(_ session: SessionID, with person: UUID, for time: ShareTime, includesEarlierOutput: Bool) {
        run { [self] in
            try await connection.share(session, with: person, for: time, includesEarlierOutput: includesEarlierOutput)
        }
    }

    // The Haven app then shows a code, and the user confirms the person there.
    func shareWithSomebodyNew(_ share: NewShare) {
        run { [self] in
            try await connection.shareWithSomebodyNew(share)
        }
    }

    // Nil counts as each person.
    func stopSharing(_ session: SessionID, with person: UUID? = nil) {
        run { [self] in
            try await connection.stopSharing(session, with: person)
        }
    }
}
