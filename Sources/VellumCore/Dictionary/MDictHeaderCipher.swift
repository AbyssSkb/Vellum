import Foundation

struct MDictPasscode: Sendable {
    fileprivate let registrationCode: [UInt8]
    fileprivate let userID: [UInt8]

    init?(registrationCode: String, userID: String) {
        guard registrationCode.utf8.count == 32, userID.utf8.count <= 4_096 else { return nil }
        let hex = Array(registrationCode.utf8)
        func nibble(_ value: UInt8) -> UInt8? {
            switch value {
            case 48...57: value - 48
            case 65...70: value - 55
            case 97...102: value - 87
            default: nil
            }
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        for index in stride(from: 0, to: hex.count, by: 2) {
            guard let high = nibble(hex[index]), let low = nibble(hex[index + 1]) else { return nil }
            bytes.append(high << 4 | low)
        }
        self.registrationCode = bytes
        self.userID = Array(userID.utf8)
    }
}

// MDict v2 header algorithm: https://github.com/lonelam/mdictlib/tree/v0.2.8/src/format
enum MDictHeaderCipher {
    static func decrypt(_ data: inout Data, passcode: MDictPasscode) {
        var key = passcode.registrationCode
        xor(&key, key: MDictIndexCipher.digest(passcode.userID))
        var bytes = Array(data)
        xor(&bytes, key: key)
        data = Data(bytes)
    }

    private static func xor(_ data: inout [UInt8], key: [UInt8]) {
        let constants = Array("expand 16-byte k".utf8)
        func word(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
            (0..<4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << (8 * $1) }
        }
        let keyWords = (0..<4).map { word(key, $0 * 4) }
        for offset in stride(from: 0, to: data.count, by: 64) {
            let counter = UInt64(offset / 64)
            let state: [UInt32] = [word(constants, 0), keyWords[0], keyWords[1], keyWords[2], keyWords[3],
                                   word(constants, 4), 0, 0, UInt32(truncatingIfNeeded: counter),
                                   UInt32(truncatingIfNeeded: counter >> 32), word(constants, 8),
                                   keyWords[0], keyWords[1], keyWords[2], keyWords[3], word(constants, 12)]
            var working = state
            for _ in 0..<4 {
                quarterRound(&working, 0, 4, 8, 12)
                quarterRound(&working, 5, 9, 13, 1)
                quarterRound(&working, 10, 14, 2, 6)
                quarterRound(&working, 15, 3, 7, 11)
                quarterRound(&working, 0, 1, 2, 3)
                quarterRound(&working, 5, 6, 7, 4)
                quarterRound(&working, 10, 11, 8, 9)
                quarterRound(&working, 15, 12, 13, 14)
            }
            for index in 0..<min(64, data.count - offset) {
                let word = working[index / 4] &+ state[index / 4]
                data[offset + index] ^= UInt8(truncatingIfNeeded: word >> (8 * (index % 4)))
            }
        }
    }

    private static func quarterRound(_ state: inout [UInt32], _ a: Int, _ b: Int, _ c: Int, _ d: Int) {
        func rotate(_ value: UInt32, _ count: Int) -> UInt32 {
            (value << count) | (value >> (32 - count))
        }
        state[b] ^= rotate(state[a] &+ state[d], 7)
        state[c] ^= rotate(state[b] &+ state[a], 9)
        state[d] ^= rotate(state[c] &+ state[b], 13)
        state[a] ^= rotate(state[d] &+ state[c], 18)
    }
}
