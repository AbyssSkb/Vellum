import Foundation
import Testing
@testable import VellumCore

@Suite("MDict LZO decompression")
struct MDictLZOTests {
    // Independent literal-run encoder follows the LZO1X fixture in mdictlib v0.2.8.
    private func literalStream(_ bytes: [UInt8]) -> Data {
        var stream: [UInt8] = []
        switch bytes.count {
        case 0: break
        case 1...238: stream.append(UInt8(17 + bytes.count))
        default:
            stream.append(0)
            var extra = bytes.count - 18
            while extra > 255 {
                stream.append(0)
                extra -= 255
            }
            stream.append(UInt8(extra))
        }
        stream.append(contentsOf: bytes)
        stream.append(contentsOf: [17, 0, 0])
        return Data(stream)
    }

    @Test(arguments: [0, 1, 2, 3, 4, 238, 239, 273, 528, 1_024])
    func readsLiteralRuns(length: Int) throws {
        let expected = (0..<length).map { UInt8(truncatingIfNeeded: $0) }
        #expect(try MDictLZO.decompress(literalStream(expected), size: length) == Data(expected))
    }

    @Test
    func readsBackReferences() throws {
        // Three literals and an M2 lookbehind at distance three, from mdictlib's test vector.
        let compressed = Data([20, 97, 98, 99, 0x48, 0, 17, 0, 0])
        #expect(try MDictLZO.decompress(compressed, size: 6) == Data("abcabc".utf8))
    }

    @Test
    func rejectsTruncationInvalidOffsetsAndSizeMismatch() {
        let compressed = Data([20, 97, 98, 99, 0x48, 0, 17, 0, 0])
        for length in 0..<compressed.count {
            #expect(throws: DictionaryError.invalidArchive) {
                try MDictLZO.decompress(Data(compressed.prefix(length)), size: 6)
            }
        }
        for size in [0, 5, 7] {
            #expect(throws: DictionaryError.invalidArchive) { try MDictLZO.decompress(compressed, size: size) }
        }
        #expect(throws: DictionaryError.invalidArchive) {
            try MDictLZO.decompress(Data([20, 97, 98, 99, 0x48, 0xff, 17, 0, 0]), size: 6)
        }
        #expect(throws: DictionaryError.invalidArchive) {
            try MDictLZO.decompress(compressed + Data([0]), size: 6)
        }
    }
}
