import Foundation
import Testing
@testable import VellumCore

@Suite("MDict RIPEMD-128")
struct MDictRIPEMDTests {
    @Test(arguments: [
        ("", "cdf26213a150dc3ecb610f18f6b38b46"),
        ("a", "86be7afa339d0fc7cfc785e72f578d33"),
        ("abc", "c14a12199c66e4ba84636b0f69144c77"),
        ("message digest", "9e327b3d6e523062afc1132d7df9d1b8"),
        ("abcdefghijklmnopqrstuvwxyz", "fd2aa607f71dc8f510714922b371834e"),
        ("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq", "a1aa0689d0fafa2ddc22e88b49133a06"),
        ("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789", "d1e959eb179c911faea4624c60c5c702"),
        (String(repeating: "1234567890", count: 8), "3f45ef194732c2dbb2c4a2c769795fa3")
    ])
    func publishedVectors(input: String, expected: String) {
        let hex = MDictIndexCipher.digest(Array(input.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(hex == expected)
    }
}
