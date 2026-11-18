import Foundation
import Testing
@testable import VellumCore

@Suite("MDict encrypted keyword headers")
struct MDictEncryptedArchiveTests {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
    }

    @Test(arguments: [1, 3])
    func readsEncryptedDictionaryAndResources(flag: Int) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let mdx = directory.appendingPathComponent("sample.mdx")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("v2-header-\(flag).mdx"), to: mdx)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("v2-header-\(flag).mdd"), to: directory.appendingPathComponent("sample.mdd"))
        let store = DictionaryStore()

        await #expect(throws: DictionaryError.dictionaryPasscodeRequired) {
            try await store.lookup("你好", at: mdx)
        }
        try await store.setPasscode(registrationCode: "0123456789abcdeffedcba9876543211", userID: "user@example.com", at: mdx)
        await #expect(throws: DictionaryError.invalidDictionaryPasscode) {
            try await store.lookup("你好", at: mdx)
        }
        try await store.setPasscode(registrationCode: "0123456789abcdeffedcba9876543210", userID: "wrong@example.com", at: mdx)
        await #expect(throws: DictionaryError.invalidDictionaryPasscode) {
            try await store.lookup("你好", at: mdx)
        }
        try await store.setPasscode(registrationCode: "0123456789abcdeffedcba9876543210", userID: "user@example.com", at: mdx)
        #expect(try await store.lookup("你好", at: mdx)?.html == "世界")
        #expect(try await store.resource("你好.mp3", at: mdx) == Data("wave bytes".utf8))
        let other = directory.appendingPathComponent("other.mdx")
        try FileManager.default.copyItem(at: mdx, to: other)
        await #expect(throws: DictionaryError.dictionaryPasscodeRequired) {
            try await store.lookup("你好", at: other)
        }
        await #expect(throws: DictionaryError.dictionaryNotFound) {
            try await store.resource("missing.css", at: directory.appendingPathComponent("missing.mdx"))
        }
        #expect(try await store.lookup("你好", at: mdx)?.html == "世界")
        await store.forgetAllDictionaries()
        await #expect(throws: DictionaryError.dictionaryPasscodeRequired) {
            try await store.lookup("你好", at: mdx)
        }
    }

    @Test
    func corruptedEncryptedHeaderIsRejected() throws {
        let source = fixtures.appendingPathComponent("v2-header-1.mdx")
        var damaged = try Data(contentsOf: source)
        let headerLength = damaged.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        damaged[4 + headerLength + 4 + 40] ^= 0x80
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mdx")
        defer { try? FileManager.default.removeItem(at: file) }
        try damaged.write(to: file)
        let code = try #require(MDictPasscode(registrationCode: "0123456789abcdeffedcba9876543210", userID: "user@example.com"))
        #expect(throws: DictionaryError.invalidDictionaryPasscode) { try MDictArchive(url: file, passcode: code) }
    }
}
