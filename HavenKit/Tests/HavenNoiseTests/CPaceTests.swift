import CryptoKit
import Testing
@testable import HavenNoise

// The public test values are from appendix A and appendix B.1 of `draft-irtf-cfrg-cpace-21` and
// from appendix J.4 of RFC 9380.
struct CPaceTests {
    private static let secret = Array("Password".utf8)
    private static let channel = bytes("0b415f696e69746961746f720b425f726573706f6e646572")
    private static let sessionID = bytes("7e4b4791d6a8ef019b936c79fb7f2c57")
    private static let scalarOfA = bytes("21b4f4bd9e64ed355c3eb676a28ebedaf6d8f17bdc365995b319097153044080")
    private static let scalarOfB = bytes("848b0779ff415f0af4ea14df9dd1d3c29ac41d836c7808896c4eba19c51ac40a")
    private static let shareOfA = bytes("1d13c89278cdadd826f6d8d7f887701430f8380ddc17611cdd6dc989ce0c9f32")
    private static let shareOfB = bytes("248cccf6d5cdc3646f0ad593f9e6cef4e69d4945f8372e623512ecea32185623")
    private static let sessionKey = bytes("6e19b875f7a561d6b3ca3dbb9ef42ac55de3e717881018204b8922b4d5e53bb2aa82c300bea7b65d2b671da71922ddf6472301b79bc270adfa8bf413285f2263")

    // The numbers of RFC 9380 have the highest byte first. The field has the lowest byte first.
    private func field(_ hex: String) -> [UInt8] {
        bytes(hex).reversed()
    }

    private func side(_ role: CPaceSide.Role, secret: String = "123456", channel: [UInt8] = [1], sessionID: [UInt8] = [2, 3]) throws -> CPaceSide {
        try CPaceSide(role: role, secret: Array(secret.utf8), channel: channel, sessionID: sessionID, associatedData: role == .initiator ? [10] : [20])
    }

    private func keys(_ first: CPaceSide, _ second: CPaceSide) throws -> (first: CPaceKeys, second: CPaceKeys) {
        (
            try first.keys(otherShare: second.share, otherAssociatedData: [20]),
            try second.keys(otherShare: first.share, otherAssociatedData: [10])
        )
    }

    @Test func theLengthBeforeBytesHasTheFormOfTheSpecification() {
        #expect(CPace.prependLength([]) == bytes("00"))
        #expect(CPace.prependLength(Array("1234".utf8)) == bytes("0431323334"))
        #expect(CPace.prependLength(Array(0..<127)) == [0x7F] + Array(0..<127))
        #expect(CPace.prependLength(Array(0..<128)) == [0x80, 0x01] + Array(0..<128))
        #expect(CPace.lengthValues(Array("1234".utf8), Array("5".utf8), [], Array("678".utf8)) == bytes("043132333401350003363738"))
    }

    @Test(arguments: [
        ("608d892b641f0328523802a6603427c26e55e6f27e71a91a478148d45b5093cd", "51125222da5e763d97f3c10fcc92ea6860b9ccbbd2eb1285728f566721c1e65b"),
        ("46f5b22494bfeaa7f232cc8d054be68561af50230234d7d1d63d1d9abeca8da5", "7d56d1e08cb0ccb92baf069c18c49bb5a0dcd927eff8dcf75ca921ef7f3e6eeb"),
        ("235fe40c443766ce7e18111c33862d66c3b33267efa50d50f9e8e5d252a40aaa", "3fbe66b9c9883d79e8407150e7c2a1c8680bee496c62fabe4619a72b3cabe90f"),
        ("001e92a544463bda9bd04ddbe3d6eed248f82de32f522669efc5ddce95f46f5b", "227e0bb89de700385d19ec40e857db6e6a3e634b1c32962f370d26f84ff19683"),
        ("1a68a1af9f663592291af987203393f707305c7bac9c8d63d6a729bdc553dc19", "3bcd651ee54d5f7b6013898aab251ee8ecc0688166fce6e9548d38472f6bd196"),
        ("005fe8a7b8fef0a16c105e6cadf5a6740b3365e18692a9c05bfbb4d97f645a6a", "36b4df0c864c64707cbf6cf36e9ee2c09a6cb93b28313c169be29561bb904f98"),
        ("1347edbec6a2b5d8c02e058819819bee177077c9d10a4ce165aab0fd0252261a", "3fa114783a505c0b2b2fbeef0102853c0b494e7757f2a089d0daae7ed9a0db2b"),
    ])
    func theMapGivesThePointsOfRFC9380(input: String, point: String) {
        #expect(Elligator2.map(field(input)) == field(point))
    }

    @Test func aNumberOfTheFieldHasOneFormBelowTheModulus() {
        let modulus: [UInt8] = [0xED] + [UInt8](repeating: 0xFF, count: 30) + [0x7F]
        let modulusAndOne: [UInt8] = [0xEE] + [UInt8](repeating: 0xFF, count: 30) + [0x7F]
        let allBits = [UInt8](repeating: 0xFF, count: 32)
        let one: [UInt8] = [1] + [UInt8](repeating: 0, count: 31)

        #expect(FieldElement(bytes: modulus).bytes == [UInt8](repeating: 0, count: 32))
        #expect(FieldElement(bytes: modulusAndOne).bytes == one)
        // The highest bit does not count. So this is 2^255 - 1, which is 18.
        #expect(FieldElement(bytes: allBits).bytes == [18] + [UInt8](repeating: 0, count: 31))
        #expect((FieldElement.zero - .one).bytes == [0xEC] + [UInt8](repeating: 0xFF, count: 30) + [0x7F])
    }

    @Test func theFieldCountsAsTheNumbersDo() {
        var generator = SystemRandomNumberGenerator()
        let inverseExponent: [UInt8] = [0xEB] + [UInt8](repeating: 0xFF, count: 30) + [0x7F]

        for _ in 0..<200 {
            let first = FieldElement(bytes: (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            let second = FieldElement(bytes: (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })

            #expect(((first + second) - second).bytes == first.bytes)
            #expect((first * second).bytes == (second * first).bytes)
            #expect((first * (second + .one)).bytes == (first * second + first).bytes)
            #expect((first * first.power(inverseExponent)).bytes == FieldElement.one.bytes)
            #expect(first.equalMask(first) == UInt64.max)
            #expect(first.equalMask(first + .one) == 0)
            #expect(FieldElement.choose(first, or: second, mask: .max).bytes == first.bytes)
            #expect(FieldElement.choose(first, or: second, mask: 0).bytes == second.bytes)
        }
    }

    @Test func theStartPointIsTheValueOfTheSpecification() {
        let text = CPace.generatorString(secret: Self.secret, channel: Self.channel, sessionID: Self.sessionID)

        #expect(text.count == 170)
        #expect(Array(text.prefix(19)) == bytes("0843506163653235350850617373776f72646d"))
        #expect(Array(text.dropFirst(19).prefix(109)) == [UInt8](repeating: 0, count: 109))
        #expect(Array(text.suffix(42)) == bytes("180b415f696e69746961746f720b425f726573706f6e646572107e4b4791d6a8ef019b936c79fb7f2c57"))
        #expect(Array(SHA512.hash(data: text).prefix(32)) == bytes("03998087bdb1a2617bbe25ef5a7c18cd4f84f902328701790958755ee4aed1d3"))
        #expect(CPace.generator(secret: Self.secret, channel: Self.channel, sessionID: Self.sessionID) == bytes("d04bf6d41f6a289632a2e929fa29bebd51092512a7829fdde7d314b62f05a73f"))
    }

    @Test func theTwoSidesGetTheValuesOfTheSpecification() throws {
        let a = try CPaceSide(role: .initiator, secret: Self.secret, channel: Self.channel, sessionID: Self.sessionID, associatedData: Array("ADa".utf8), scalar: try #require(NoisePrivateKey(bytes: Self.scalarOfA)))
        let b = try CPaceSide(role: .responder, secret: Self.secret, channel: Self.channel, sessionID: Self.sessionID, associatedData: Array("ADb".utf8), scalar: try #require(NoisePrivateKey(bytes: Self.scalarOfB)))

        let keysOfA = try a.keys(otherShare: b.share, otherAssociatedData: Array("ADb".utf8))
        let keysOfB = try b.keys(otherShare: a.share, otherAssociatedData: Array("ADa".utf8))

        #expect(a.share == Self.shareOfA)
        #expect(b.share == Self.shareOfB)
        #expect(keysOfA.sessionKey.withUnsafeBytes { Array($0) } == Self.sessionKey)
        #expect(keysOfB.sessionKey.withUnsafeBytes { Array($0) } == Self.sessionKey)
    }

    // A point of low order gives the same result for each secret number.
    @Test(arguments: [
        "0000000000000000000000000000000000000000000000000000000000000000",
        "0100000000000000000000000000000000000000000000000000000000000000",
        "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
        "e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800",
        "5f9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f1157",
        "edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
        "eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
    ])
    func aShareThatProvesNothingGivesAnError(share: String) throws {
        let side = try side(.responder)

        #expect(throws: NoiseError.invalidKey) {
            _ = try side.keys(otherShare: bytes(share), otherAssociatedData: [10])
        }
    }

    @Test(arguments: [
        ("daffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff", "d8e2c776bbacd510d09fd9278b7edcd25fc5ae9adfba3b6e040e8d3b71b21806"),
        ("dbffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff", "c85c655ebe8be44ba9c0ffde69f2fe10194458d137f09bbff725ce58803cdb38"),
        ("d9ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff", "db64dafa9b8fdd136914e61461935fe92aa372cb056314e1231bc4ec12417456"),
        ("cdeb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b880", "e062dcd5376d58297be2618c7498f55baa07d7e03184e8aada20bca28888bf7a"),
        ("4c9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f11d7", "993c6ad11c4c29da9a56f7691fd0ff8d732e49de6250b6c2e80003ff4629a175"),
    ])
    func theHighestBitOfAShareDoesNotCount(share: String, result: String) throws {
        let scalar = try #require(NoisePrivateKey(bytes: bytes("af46e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449aff")))

        #expect(try scalar.sharedSecret(with: try #require(NoisePublicKey(bytes(share)))) == bytes(result))
    }

    @Test func twoSidesWithTheSameSecretGetTheSameKeys() throws {
        let keys = try keys(try side(.initiator), try side(.responder))

        #expect(keys.first.accepts(proof: keys.second.proof))
        #expect(keys.second.accepts(proof: keys.first.proof))
        #expect(keys.first.key(named: "data") == keys.second.key(named: "data"))
        #expect(keys.first.key(named: "data").count == 32)
        #expect(keys.first.key(named: "data") != keys.first.key(named: "code"))
        #expect(keys.first.proof.count == CPace.proofLength)
        #expect(keys.first.proof != keys.second.proof)
    }

    @Test func aDifferentSecretGivesNoProofAndADifferentKey() throws {
        let keys = try keys(try side(.initiator, secret: "123456"), try side(.responder, secret: "123457"))

        #expect(!keys.first.accepts(proof: keys.second.proof))
        #expect(!keys.second.accepts(proof: keys.first.proof))
        #expect(keys.first.key(named: "data") != keys.second.key(named: "data"))
    }

    @Test func aDifferentChannelOrSessionGivesNoProof() throws {
        let otherChannel = try keys(try side(.initiator, channel: [1]), try side(.responder, channel: [9]))
        let otherSession = try keys(try side(.initiator, sessionID: [2, 3]), try side(.responder, sessionID: [2, 4]))

        #expect(!otherChannel.first.accepts(proof: otherChannel.second.proof))
        #expect(!otherChannel.second.accepts(proof: otherChannel.first.proof))
        #expect(!otherSession.first.accepts(proof: otherSession.second.proof))
        #expect(!otherSession.second.accepts(proof: otherSession.first.proof))
    }

    @Test func aSideDoesNotAcceptItsOwnProofOrAProofOfADifferentRun() throws {
        let run = try keys(try side(.initiator), try side(.responder))
        let otherRun = try keys(try side(.initiator), try side(.responder))

        #expect(!run.first.accepts(proof: run.first.proof))
        #expect(!run.first.accepts(proof: otherRun.second.proof))
        #expect(!run.first.accepts(proof: []))
    }

    @Test func dataOfASideThatSomebodyChangedGivesNoProof() throws {
        let a = try side(.initiator)
        let b = try side(.responder)

        let keysOfA = try a.keys(otherShare: b.share, otherAssociatedData: [21])
        let keysOfB = try b.keys(otherShare: a.share, otherAssociatedData: [10])

        #expect(!keysOfA.accepts(proof: keysOfB.proof))
        #expect(!keysOfB.accepts(proof: keysOfA.proof))
    }

    @Test func eachRunHasADifferentShareForTheSameSecret() throws {
        #expect(try side(.initiator).share != (try side(.initiator).share))
    }
}
