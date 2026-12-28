import Foundation
import HavenNoise
import Testing
@testable import HavenClient

struct LockProofsTests {
    private let keys: LockProofs.Keys = [UUID(): NoisePrivateKey(), UUID(): NoisePrivateKey()]

    @Test func aStoredChoiceHasAProofAfterANewStart() throws {
        let stored = try JSONEncoder().encode(LockProofs(of: [.lockIsOff], with: keys))

        let read = try JSONDecoder().decode(LockProofs.self, from: stored)

        #expect(read.prove(.lockIsOff, with: keys))
        #expect(!read.prove(.toolReachesOtherMacsWhileLocked, with: keys))
    }

    @Test func aProgramWithoutTheKeysCannotMakeTheProof() {
        let ownKeys = keys.mapValues { _ in NoisePrivateKey() }

        #expect(!LockProofs().prove(.lockIsOff, with: keys))
        #expect(!LockProofs(of: [.lockIsOff], with: ownKeys).prove(.lockIsOff, with: keys))
    }

    @Test func aNewHavenNeedsAProofToo() {
        let proofs = LockProofs(of: [.lockIsOff], with: keys)
        let withANewHaven = keys.merging([UUID(): NoisePrivateKey()]) { first, _ in first }

        #expect(!proofs.prove(.lockIsOff, with: withANewHaven))
    }

    @Test func withoutAnotherMacNoProofIsNecessary() {
        #expect(LockProofs().prove(.lockIsOff, with: [:]))
    }
}
