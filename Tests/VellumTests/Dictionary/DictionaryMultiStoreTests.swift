import Foundation
import Testing
@testable import VellumCore

@Suite("Multiple dictionary storage")
struct DictionaryMultiStoreTests {
    @Test
    func lookupsAndSameNamedResourcesStayInTheirOwnDictionary() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var urls: [URL] = []
        for name in ["first", "second"] {
            let directory = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let mdx = directory.appendingPathComponent("dictionary.mdx")
            try MDictFixture(entries: [("alias", Data("@@@LINK=hello".utf8)), ("hello", Data(name.utf8))]).data.write(to: mdx)
            try MDictFixture(entries: [("\\style.css", Data(name.utf8))], resource: true).data.write(to: directory.appendingPathComponent("dictionary.mdd"))
            urls.append(mdx)
        }
        let store = DictionaryStore()
        for (url, expected) in zip(urls, ["first", "second"]) {
            #expect(try await store.lookup("alias", at: url)?.html == expected)
            #expect(try await store.resource("style.css", at: url) == Data(expected.utf8))
        }
        #expect(try await store.lookup("hello", at: urls[0])?.html == "first")
        #expect(try await store.resource("style.css", at: urls[0]) == Data("first".utf8))
        try MDictFixture(entries: [("hello", Data("updated".utf8))]).data.write(to: urls[0], options: .atomic)
        try MDictFixture(entries: [("\\style.css", Data("updated".utf8))], resource: true).data.write(
            to: urls[0].deletingPathExtension().appendingPathExtension("mdd"), options: .atomic
        )
        #expect(try await store.lookup("hello", at: urls[0])?.html == "first")
        #expect(try await store.resource("style.css", at: urls[0]) == Data("first".utf8))
        await store.discardCachedArchive(at: urls[0])
        #expect(try await store.lookup("hello", at: urls[0])?.html == "updated")
        #expect(try await store.resource("style.css", at: urls[0]) == Data("updated".utf8))
        #expect(try await store.lookup("hello", at: urls[1])?.html == "second")
    }

    @Test
    func credentialsRemainSeparateAndCanBeRemovedIndividually() async throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("first.mdx")
        let second = root.appendingPathComponent("second.mdx")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("v2-header-1.mdx"), to: first)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("v2-header-3.mdx"), to: second)
        let store = DictionaryStore()
        let code = "0123456789abcdeffedcba9876543210"
        try await store.setPasscode(registrationCode: code, userID: "user@example.com", at: first)
        await #expect(throws: DictionaryError.dictionaryPasscodeRequired) { try await store.lookup("你好", at: second) }
        try await store.setPasscode(registrationCode: code, userID: "user@example.com", at: second)
        #expect(try await store.lookup("你好", at: first)?.html == "世界")
        #expect(try await store.lookup("你好", at: second)?.html == "世界")
        await store.discardCachedArchive(at: first)
        #expect(try await store.lookup("你好", at: first)?.html == "世界")
        let unprotected = root.appendingPathComponent("local.mdx")
        try MDictFixture(entries: [("sample", Data("old".utf8))]).data.write(to: unprotected)
        #expect(try await store.lookup("sample", at: unprotected)?.html == "old")
        try MDictFixture(entries: [("sample", Data("new".utf8))]).data.write(to: unprotected, options: .atomic)
        await store.discardCachedArchives()
        #expect(try await store.lookup("sample", at: unprotected)?.html == "new")
        #expect(try await store.lookup("你好", at: first)?.html == "世界")
        await store.forgetDictionary(at: first)
        await #expect(throws: DictionaryError.dictionaryPasscodeRequired) { try await store.lookup("你好", at: first) }
        #expect(try await store.lookup("你好", at: second)?.html == "世界")
    }

    @Test
    func multipleIndexesStayOpenUntilTheirDictionaryIsInvalidated() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DictionaryStore()
        var urls: [URL] = []
        for index in 0..<5 {
            let url = root.appendingPathComponent("\(index).mdx")
            try MDictFixture(entries: [("word", Data("old".utf8))]).data.write(to: url)
            urls.append(url)
        }
        for url in urls.prefix(4) { #expect(try await store.lookup("word", at: url)?.html == "old") }
        try MDictFixture(entries: [("word", Data("new".utf8))]).data.write(to: urls[0], options: .atomic)
        #expect(try await store.lookup("word", at: urls[1])?.html == "old")
        #expect(try await store.lookup("word", at: urls[4])?.html == "old")
        #expect(try await store.lookup("word", at: urls[0])?.html == "old")
        await store.forgetDictionary(at: urls[0])
        #expect(try await store.lookup("word", at: urls[0])?.html == "new")
    }
}
