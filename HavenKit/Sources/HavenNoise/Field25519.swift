// A number modulo 2^255 - 19, the field of Curve25519. It has five parts of 51 bits.
//
// A value of this type can come from the code of a pairing. So no function here has a branch or
// an index that depends on a value. A choice between two values is a mask, and each loop has a
// fixed number of turns. The compiler can still change this, so check the machine code of a release build
// after a new version of Swift.
struct FieldElement: Sendable {
    private static let partBits: UInt64 = 51
    private static let mask: UInt64 = (1 << 51) - 1

    private var parts: (UInt64, UInt64, UInt64, UInt64, UInt64)

    static let zero = FieldElement(small: 0)
    static let one = FieldElement(small: 1)

    init(small value: UInt64) {
        parts = (value, 0, 0, 0, 0)
    }

    // The 32 bytes of a coordinate, with the lowest byte first. The highest bit does not count,
    // as RFC 7748 says for Curve25519. A value above the modulus is permitted.
    init(bytes: [UInt8]) {
        precondition(bytes.count == 32)
        func word(_ start: Int) -> UInt64 {
            var value: UInt64 = 0
            for offset in 0..<8 {
                value |= UInt64(bytes[start + offset]) << UInt64(8 * offset)
            }
            return value
        }
        parts = (
            word(0) & Self.mask,
            (word(6) >> 3) & Self.mask,
            (word(12) >> 6) & Self.mask,
            (word(19) >> 1) & Self.mask,
            (word(24) >> 12) & Self.mask
        )
    }

    // The one form of the number below the modulus, as 32 bytes with the lowest byte first.
    var bytes: [UInt8] {
        var value = self
        value.carry()
        value.carry()

        // The number is now below 2^255. It is the modulus or more when 19 more reaches 2^255.
        var above = (value.parts.0 &+ 19) >> Self.partBits
        above = (value.parts.1 &+ above) >> Self.partBits
        above = (value.parts.2 &+ above) >> Self.partBits
        above = (value.parts.3 &+ above) >> Self.partBits
        above = (value.parts.4 &+ above) >> Self.partBits

        value.parts.0 &+= 19 &* above
        value.parts.1 &+= value.parts.0 >> Self.partBits
        value.parts.0 &= Self.mask
        value.parts.2 &+= value.parts.1 >> Self.partBits
        value.parts.1 &= Self.mask
        value.parts.3 &+= value.parts.2 >> Self.partBits
        value.parts.2 &= Self.mask
        value.parts.4 &+= value.parts.3 >> Self.partBits
        value.parts.3 &= Self.mask
        value.parts.4 &= Self.mask

        let words = [
            value.parts.0 | value.parts.1 << 51,
            value.parts.1 >> 13 | value.parts.2 << 38,
            value.parts.2 >> 26 | value.parts.3 << 25,
            value.parts.3 >> 39 | value.parts.4 << 12,
        ]
        return words.flatMap { word in (0..<8).map { UInt8(truncatingIfNeeded: word >> UInt64(8 * $0)) } }
    }

    // Moves what is above 51 bits of each part to the next part. What is above the last part
    // comes back in the first one times 19, because 2^255 is 19 modulo the modulus.
    private mutating func carry() {
        parts.1 &+= parts.0 >> Self.partBits
        parts.0 &= Self.mask
        parts.2 &+= parts.1 >> Self.partBits
        parts.1 &= Self.mask
        parts.3 &+= parts.2 >> Self.partBits
        parts.2 &= Self.mask
        parts.4 &+= parts.3 >> Self.partBits
        parts.3 &= Self.mask
        parts.0 &+= 19 &* (parts.4 >> Self.partBits)
        parts.4 &= Self.mask
    }

    static func + (first: FieldElement, second: FieldElement) -> FieldElement {
        var result = first
        result.parts.0 &+= second.parts.0
        result.parts.1 &+= second.parts.1
        result.parts.2 &+= second.parts.2
        result.parts.3 &+= second.parts.3
        result.parts.4 &+= second.parts.4
        result.carry()
        return result
    }

    // Two times the modulus comes first. So no part goes below zero.
    static func - (first: FieldElement, second: FieldElement) -> FieldElement {
        var result = first
        result.parts.0 = result.parts.0 &+ 0xFFFFFFFFFFFDA &- second.parts.0
        result.parts.1 = result.parts.1 &+ 0xFFFFFFFFFFFFE &- second.parts.1
        result.parts.2 = result.parts.2 &+ 0xFFFFFFFFFFFFE &- second.parts.2
        result.parts.3 = result.parts.3 &+ 0xFFFFFFFFFFFFE &- second.parts.3
        result.parts.4 = result.parts.4 &+ 0xFFFFFFFFFFFFE &- second.parts.4
        result.carry()
        return result
    }

    static prefix func - (value: FieldElement) -> FieldElement {
        zero - value
    }

    static func * (first: FieldElement, second: FieldElement) -> FieldElement {
        let (a0, a1, a2, a3, a4) = (UInt128(first.parts.0), UInt128(first.parts.1), UInt128(first.parts.2), UInt128(first.parts.3), UInt128(first.parts.4))
        let (b0, b1, b2, b3, b4) = (UInt128(second.parts.0), UInt128(second.parts.1), UInt128(second.parts.2), UInt128(second.parts.3), UInt128(second.parts.4))
        let (c1, c2, c3, c4) = (b1 &* 19, b2 &* 19, b3 &* 19, b4 &* 19)

        var r0 = a0 &* b0 &+ a1 &* c4 &+ a2 &* c3 &+ a3 &* c2 &+ a4 &* c1
        var r1 = a0 &* b1 &+ a1 &* b0 &+ a2 &* c4 &+ a3 &* c3 &+ a4 &* c2
        var r2 = a0 &* b2 &+ a1 &* b1 &+ a2 &* b0 &+ a3 &* c4 &+ a4 &* c3
        var r3 = a0 &* b3 &+ a1 &* b2 &+ a2 &* b1 &+ a3 &* b0 &+ a4 &* c4
        var r4 = a0 &* b4 &+ a1 &* b3 &+ a2 &* b2 &+ a3 &* b1 &+ a4 &* b0

        let mask = UInt128(Self.mask)
        r1 &+= r0 >> 51
        r0 &= mask
        r2 &+= r1 >> 51
        r1 &= mask
        r3 &+= r2 >> 51
        r2 &= mask
        r4 &+= r3 >> 51
        r3 &= mask
        r0 &+= 19 &* (r4 >> 51)
        r4 &= mask

        var result = FieldElement.zero
        result.parts = (
            UInt64(truncatingIfNeeded: r0 & mask),
            UInt64(truncatingIfNeeded: r1 &+ (r0 >> 51)),
            UInt64(truncatingIfNeeded: r2),
            UInt64(truncatingIfNeeded: r3),
            UInt64(truncatingIfNeeded: r4)
        )
        return result
    }

    // The exponent is a fixed number of this file and no secret. So its bits can choose the steps.
    func power(_ exponent: [UInt8]) -> FieldElement {
        var result = FieldElement.one
        for byte in exponent.reversed() {
            for bit in (0..<8).reversed() {
                result = result * result
                if byte >> UInt8(bit) & 1 == 1 {
                    result = result * self
                }
            }
        }
        return result
    }

    // All bits set when the two numbers are equal, and zero when they are not.
    func equalMask(_ other: FieldElement) -> UInt64 {
        var difference: UInt8 = 0
        for (first, second) in zip(bytes, other.bytes) {
            difference |= first ^ second
        }
        // The difference is 0 to 255. Only for 0 does the subtraction set the high bits.
        return 0 &- ((UInt64(difference) &- 1) >> 63)
    }

    // The first value for a mask with all bits set, and the second value for a mask of zero.
    static func choose(_ first: FieldElement, or second: FieldElement, mask: UInt64) -> FieldElement {
        var result = second
        result.parts.0 ^= mask & (first.parts.0 ^ second.parts.0)
        result.parts.1 ^= mask & (first.parts.1 ^ second.parts.1)
        result.parts.2 ^= mask & (first.parts.2 ^ second.parts.2)
        result.parts.3 ^= mask & (first.parts.3 ^ second.parts.3)
        result.parts.4 ^= mask & (first.parts.4 ^ second.parts.4)
        return result
    }
}

// The Elligator 2 map of RFC 9380, section 6.7.1, for Curve25519. It makes the first coordinate
// of a point of the curve from each number of the field. The second coordinate has no use here.
enum Elligator2 {
    // The number J of the curve, and the number Z of the map for this curve.
    private static let curveJ = FieldElement(small: 486662)
    private static let two = FieldElement(small: 2)
    // The modulus minus 2. A number to this power is its inverse.
    private static let inverseExponent: [UInt8] = [0xEB] + [UInt8](repeating: 0xFF, count: 30) + [0x7F]
    // Half of the modulus minus 1. A square to this power is 1.
    private static let squareExponent: [UInt8] = [0xF6] + [UInt8](repeating: 0xFF, count: 30) + [0x3F]

    // 32 bytes in and 32 bytes out, each with the lowest byte first.
    static func map(_ bytes: [UInt8]) -> [UInt8] {
        let input = FieldElement(bytes: bytes)

        // 1 + 2 * u^2 is never zero for this curve: -1 is a square and 2 * u^2 is not.
        let denominator = FieldElement.one + two * input * input
        let first = -curveJ * denominator.power(inverseExponent)
        let curveValue = first * (first * first + curveJ * first + .one)
        let isOnTheCurve = curveValue.power(squareExponent).equalMask(.one)
        let second = -first - curveJ
        return FieldElement.choose(first, or: second, mask: isOnTheCurve).bytes
    }
}
