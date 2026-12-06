import Darwin
import Testing
@testable import HavenCore
@testable import HavenDaemon

struct ClientCheckTests {
    private func socketPair() throws -> (Int32, Int32) {
        var ends: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        return (ends[0], ends[1])
    }

    @Test func aBuildWithoutATeamAcceptsAProgramOfTheSameUser() throws {
        let (daemonEnd, clientEnd) = try socketPair()
        defer {
            Descriptor.close(daemonEnd)
            Descriptor.close(clientEnd)
        }

        let refusal = ClientCheck(team: nil).refusal(for: daemonEnd)

        #expect(refusal == nil)
    }

    @Test func aSignedBuildRefusesAProgramOfADifferentTeam() throws {
        let (daemonEnd, clientEnd) = try socketPair()
        defer {
            Descriptor.close(daemonEnd)
            Descriptor.close(clientEnd)
        }

        let refusal = ClientCheck(team: "AAAAAAAAAA").refusal(for: daemonEnd)

        #expect(refusal == "Haven accepts only programs of its own developer.")
    }

    // The test runner of the toolchain is signed by a team of Apple. So the check of a client of
    // the same team can run here, with the test process at the two ends of the socket.
    @Test(.enabled(if: ClientCheck.ofThisProgram().team != nil, "The test runner has no team."))
    func aSignedBuildAcceptsAProgramOfItsOwnTeam() throws {
        let (daemonEnd, clientEnd) = try socketPair()
        defer {
            Descriptor.close(daemonEnd)
            Descriptor.close(clientEnd)
        }

        let refusal = ClientCheck.ofThisProgram().refusal(for: daemonEnd)

        #expect(refusal == nil)
    }
}
