import Foundation
import Testing
@testable import VellumCore

@Suite("MDict legacy formats")
struct MDictLegacyFormatTests {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
    }

    @Test(arguments: ["v1-utf8", "v1-utf16", "v1-gb18030", "v1-big5", "v2-utf16le", "v2-gb18030", "v2-big5"])
    func readsChineseWordsAndDefinitions(name: String) async throws {
        let url = fixtures.appendingPathComponent(name + ".mdx")
        let entry = try await DictionaryStore().lookup("你好", at: url)
        #expect(entry?.word == "你好")
        #expect(entry?.html == "世界")
        #expect(try await DictionaryStore().lookup("不存在", at: url) == nil)
    }

    @Test
    func readsLegacyLittleEndianV2IndexAndRejectsCorruptHeader() async throws {
        let url = fixtures.appendingPathComponent("v2-legacy-little-endian.mdx")
        #expect(try await DictionaryStore().lookup("你好", at: url)?.html == "世界")

        var damaged = try Data(contentsOf: url)
        let headerLength = damaged.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        damaged[4 + headerLength + 4 + 40] ^= 0x80
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mdx")
        defer { try? FileManager.default.removeItem(at: file) }
        try damaged.write(to: file)
        #expect(throws: DictionaryError.invalidArchive) { try MDictArchive(url: file) }
    }

    @Test
    func readsFourByteGB18030Characters() async throws {
        let url = fixtures.appendingPathComponent("v2-gb18030-4byte.mdx")
        let entry = try await DictionaryStore().lookup("𠀀", at: url)
        #expect(entry?.html == "𠀁")
    }

    @Test
    func readsLegacyResourceVolume() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let mdx = directory.appendingPathComponent("sample.mdx")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("v1-utf8.mdx"), to: mdx)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("v1-utf16.mdd"), to: directory.appendingPathComponent("sample.mdd"))
        let store = DictionaryStore()
        #expect(try await store.lookup("你好", at: mdx)?.html == "世界")
        #expect(try await store.resource("你好.mp3", at: mdx) == Data("wave bytes".utf8))
    }

    @Test
    func rejectsTruncatedLegacyArchive() async throws {
        let bytes = try Data(contentsOf: fixtures.appendingPathComponent("v1-utf8.mdx"))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mdx")
        defer { try? FileManager.default.removeItem(at: file) }
        try bytes.dropLast().write(to: file)
        #expect(throws: DictionaryError.invalidArchive) { try MDictArchive(url: file) }
    }
}
