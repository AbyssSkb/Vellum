import Foundation

// MDict v2 derives its key from the index checksum and a fixed format constant.
// RIPEMD-128 specification: https://homes.esat.kuleuven.be/~bosselae/ripemd/rmd128.txt
enum MDictIndexCipher {
    static func decrypt(_ data: inout Data, checksum: Data.SubSequence) {
        let key = digest(Array(checksum) + [0x95, 0x36, 0, 0])
        data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            var previous: UInt8 = 0x36
            for i in bytes.indices {
                let value = bytes[i]
                bytes[i] = (value >> 4 | value << 4) ^ previous ^ UInt8(truncatingIfNeeded: i) ^ key[i % 16]
                previous = value
            }
        }
    }

    static func digest(_ input: [UInt8]) -> [UInt8] {
        let order = [
             0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,15,
             7, 4,13, 1,10, 6,15, 3,12, 0, 9, 5, 2,14,11, 8,
             3,10,14, 4, 9,15, 8, 1, 2, 7, 0, 6,13,11, 5,12,
             1, 9,11,10, 0, 8,12, 4,13, 3, 7,15,14, 5, 6, 2
        ]
        let parallelOrder = [
             5,14, 7, 0, 9, 2,11, 4,13, 6,15, 8, 1,10, 3,12,
             6,11, 3, 7, 0,13, 5,10,14,15, 8,12, 4, 9, 1, 2,
            15, 5, 1, 3, 7,14, 6, 9,11, 8,12, 2,10, 0, 4,13,
             8, 6, 4, 1, 3,11,15, 0, 5,12, 2,13, 9, 7,10,14
        ]
        let shifts = [
            11,14,15,12, 5, 8, 7, 9,11,13,14,15, 6, 7, 9, 8,
             7, 6, 8,13,11, 9, 7,15, 7,12,15, 9,11, 7,13,12,
            11,13, 6, 7,14, 9,13,15,14, 8,13, 6, 5,12, 7, 5,
            11,12,14,15,14,15, 9, 8, 9,14, 5, 6, 8, 6, 5,12
        ]
        let parallelShifts = [
             8, 9, 9,11,13,15,15, 5, 7, 7, 8,11,14,14,12, 6,
             9,13,15, 7,12, 8, 9,11, 7, 7,12, 7, 6,15,13,11,
             9, 7,15,11, 8, 6, 6,14,12,13, 5,14,13,13, 7, 5,
            15, 5, 8,11,14,14, 6,14, 6, 9,12, 9,12, 5,15, 8
        ]
        let constants: [UInt32] = [0, 0x5a827999, 0x6ed9eba1, 0x8f1bbcdc]
        let parallelConstants: [UInt32] = [0x50a28be6, 0x5c4dd124, 0x6d703ef3, 0]
        var padded = input
        let bitLength = UInt64(input.count) &* 8
        padded.append(0x80)
        while padded.count % 64 != 56 { padded.append(0) }
        padded.append(contentsOf: (0..<8).map { UInt8(truncatingIfNeeded: bitLength >> (8 * $0)) })
        var state: [UInt32] = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476]
        for offset in stride(from: 0, to: padded.count, by: 64) {
            var words = [UInt32](repeating: 0, count: 16)
            for i in 0..<64 { words[i / 4] |= UInt32(padded[offset + i]) << (8 * (i % 4)) }
            var (a, b, c, d) = (state[0], state[1], state[2], state[3])
            var (aa, bb, cc, dd) = (a, b, c, d)
            for i in 0..<64 {
                let round = i / 16
                let value = rotate(a &+ function(round, b, c, d) &+ words[order[i]] &+ constants[round], shifts[i])
                (a, b, c, d) = (d, value, b, c)
                let other = rotate(aa &+ function(3 - round, bb, cc, dd) &+ words[parallelOrder[i]]
                                   &+ parallelConstants[round], parallelShifts[i])
                (aa, bb, cc, dd) = (dd, other, bb, cc)
            }
            state = [state[1] &+ c &+ dd, state[2] &+ d &+ aa,
                     state[3] &+ a &+ bb, state[0] &+ b &+ cc]
        }
        return state.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } }
    }

    private static func function(_ round: Int, _ x: UInt32, _ y: UInt32, _ z: UInt32) -> UInt32 {
        switch round {
        case 0: x ^ y ^ z
        case 1: (x & y) | (~x & z)
        case 2: (x | ~y) ^ z
        default: (x & z) | (y & ~z)
        }
    }

    private static func rotate(_ value: UInt32, _ count: Int) -> UInt32 {
        (value << count) | (value >> (32 - count))
    }
}
