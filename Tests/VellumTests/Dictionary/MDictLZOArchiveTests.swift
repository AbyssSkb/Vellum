import Foundation
import Testing
@testable import VellumCore

@Suite("MDict LZO archives")
struct MDictLZOArchiveTests {
    @Test(arguments: [1, 2])
    func readsLZOKeysRecordsAndResourceVolumes(version: Int) async throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let mdx = directory.appendingPathComponent("sample.mdx")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("lzo-v\(version).mdx"), to: mdx)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("lzo-v\(version).mdd"), to: directory.appendingPathComponent("sample.mdd"))
        let store = DictionaryStore()
        #expect(try await store.lookup("你好", at: mdx)?.html == "世界")
        #expect(try await store.lookup("missing", at: mdx) == nil)
        #expect(try await store.resource("你好.mp3", at: mdx) == Data("wave bytes".utf8))
    }
}
