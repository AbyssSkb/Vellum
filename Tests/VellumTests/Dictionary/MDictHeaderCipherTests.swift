import Foundation
import Testing
@testable import VellumCore

@Suite("MDict encrypted keyword headers")
struct MDictHeaderCipherTests {
    // Generated independently with mdictlib's v2 fixture cipher.
    @Test(arguments: [
        ("0123456789abcdef0123456789abcdef", "fixture-user@example.com",
         "09e00a68aa6294aaa501fe1af125d840a9c6456c39d066db3d10b0f1374ad14d8dcefcc3f9ed6761"),
        ("00112233445566778899aabbccddeeff", "",
         "b531c412d80d826e0f7022902fdd4b8d638e55fcbdaa451faa383df08fa714d8d967ac3c12350ca5"),
        ("00112233445566778899aabbccddeeff", "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdefmore",
         "70ffe6864dd3bfe09dd5483db0be2b2a326c55d18e20102062c0d0213510b7cbcc817ad12cc2c71d")
    ])
    func decryptsIndependentKeywordHeaders(registrationCode: String, userID: String, ciphertext: String) throws {
        let passcode = try #require(MDictPasscode(registrationCode: registrationCode, userID: userID))
        var data = Data(try #require(bytes(from: ciphertext)))
        MDictHeaderCipher.decrypt(&data, passcode: passcode)
        #expect(data == Data(0..<40))
    }

    @Test
    func rejectsMalformedOrOversizedCredentials() {
        let valid = "0123456789abcdef0123456789ABCDEF"
        #expect(MDictPasscode(registrationCode: valid, userID: "") != nil)
        #expect(MDictPasscode(registrationCode: String(valid.dropLast()), userID: "") == nil)
        #expect(MDictPasscode(registrationCode: String(repeating: "g", count: 32), userID: "") == nil)
        #expect(MDictPasscode(registrationCode: String(repeating: "é", count: 16), userID: "") == nil)
        #expect(MDictPasscode(registrationCode: valid, userID: String(repeating: "é", count: 2_048)) != nil)
        #expect(MDictPasscode(registrationCode: valid, userID: String(repeating: "é", count: 2_049)) == nil)
    }

    @Test
    func wrongPasscodeDoesNotDecodeHeader() throws {
        let passcode = try #require(MDictPasscode(registrationCode: "fedcba9876543210fedcba9876543210",
                                                 userID: "fixture-user@example.com"))
        var data = Data(try #require(bytes(from: "09e00a68aa6294aaa501fe1af125d840a9c6456c39d066db3d10b0f1374ad14d8dcefcc3f9ed6761")))
        MDictHeaderCipher.decrypt(&data, passcode: passcode)
        #expect(data != Data(0..<40))
    }

    private func bytes(from hex: String) -> [UInt8]? {
        guard hex.utf8.count.isMultiple(of: 2) else { return nil }
        let chars = Array(hex.utf8)
        var result: [UInt8] = []
        for index in stride(from: 0, to: chars.count, by: 2) {
            guard let byte = UInt8(String(decoding: chars[index..<(index + 2)], as: UTF8.self), radix: 16) else { return nil }
            result.append(byte)
        }
        return result
    }
}
