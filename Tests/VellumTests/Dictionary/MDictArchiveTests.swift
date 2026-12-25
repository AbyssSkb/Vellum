import Foundation
import Testing
import zlib
@testable import VellumCore

@Suite("Local MDict archives")
struct MDictArchiveTests {
    @Test(arguments: [("coﬀee", "coffee"), ("ﬁle", "file"), ("ﬂow", "flow"),
                      ("eﬃciency", "efficiency"), ("baﬄe", "baffle")])
    func looksUpPDFLigatures(selectedText: String, headword: String) async throws {
        let archive = try MDictFixture(entries: [(headword, Data("plain".utf8))])
        let files = try DictionaryFiles(archive: archive.data)
        defer { files.cleanup() }
        let store = DictionaryStore()
        let selected = AISelectedTextNormalizer.normalized(selectedText)
        #expect(try await store.lookup(selected, at: files.mdx)?.html == "plain")
    }

    @Test
    func exactLigatureHeadwordTakesPrecedence() async throws {
        let exact = try MDictFixture(entries: [("efficiency", Data("plain".utf8)), ("eﬃciency", Data("ligature".utf8))])
        let exactFiles = try DictionaryFiles(archive: exact.data)
        defer { exactFiles.cleanup() }
        #expect(try await DictionaryStore().lookup("eﬃciency", at: exactFiles.mdx)?.html == "ligature")
    }

    @Test(arguments: [false, true])
    func readsRecordsAcrossBlockBoundaries(compressed: Bool) async throws {
        let html = "<h1>hello</h1><p>你好 — a greeting</p>"
        let archive = try MDictFixture(entries: [("hello", Data(html.utf8)), ("world", Data("<p>world</p>".utf8))], compressed: compressed, splitAt: 17)
        let files = try DictionaryFiles(archive: archive.data)
        defer { files.cleanup() }

        let store = DictionaryStore()
        let entry = try await store.lookup("hello", at: files.mdx)
        #expect(entry?.word == "hello")
        #expect(entry?.html == html)
        let missing = try await store.lookup("absent", at: files.mdx)
        #expect(missing == nil)
    }

    @Test
    func readsEncryptedKeyIndexesInDictionaryAndResourceArchives() async throws {
        let archive = try MDictFixture(entries: [("hello", Data("plain".utf8))], encrypted: "2")
        let encryptedIndex = try #require(Data(base64Encoded: "AgAAAGXcBFtXmzNKyHAWLzWL3qRoTlj73esq2Vmo/pYPoYU="))
        let files = try DictionaryFiles(archive: try encryptedIndexArchive(archive, index: encryptedIndex))
        defer { files.cleanup() }

        let sound = Data("audio".utf8)
        let resource = try MDictFixture(entries: [("\\sound.mp3", sound)], resource: true, encrypted: "2")
        let resourceIndex = try #require(Data(base64Encoded: "AgAAAD9uB+JRNDOYypyIXIX3iu1lhN8IXO/R8C0ATLSIh4QcGnVLchDmIqBsxJjZRVY="))
        try encryptedIndexArchive(resource, index: resourceIndex).write(to: files.directory.appendingPathComponent("fixture.mdd"))

        let store = DictionaryStore()
        #expect(try await store.lookup("hello", at: files.mdx)?.html == "plain")
        #expect(try await store.resource("sound.mp3", at: files.mdx) == sound)
        #expect(try await store.lookup("missing", at: files.mdx) == nil)
    }

    @Test
    func rejectsCorruptEncryptedKeyIndex() async throws {
        let archive = try MDictFixture(entries: [("hello", Data("plain".utf8))], encrypted: "2")
        let encryptedIndex = try #require(Data(base64Encoded: "AgAAAGXcBFtXmzNKyHAWLzWL3qRoTlj73esq2Vmo/pYPoYU="))
        var corrupted = try encryptedIndexArchive(archive, index: encryptedIndex)
        corrupted[archive.keyIndexChecksumOffset + 5] ^= 1
        try await expectInvalidArchive(corrupted)
    }

    @Test
    func preservesDuplicateHeadwordsInRecordOrder() async throws {
        let archive = try MDictFixture(entries: [("hello", Data("<p>first</p>".utf8)), ("hello", Data("<p>second</p>".utf8))])
        let files = try DictionaryFiles(archive: archive.data)
        defer { files.cleanup() }

        let entry = try await DictionaryStore().lookup("hello", at: files.mdx)
        let html = try #require(entry?.html)
        #expect(html.contains("<p>first</p>"))
        #expect(html.contains("<p>second</p>"))
        #expect(try #require(html.range(of: "first")).lowerBound < #require(html.range(of: "second")).lowerBound)
    }

    @Test
    func exactSpellingWinsEvenWhenTheNormalizedGroupExceedsTheBudget() throws {
        let entries = [("HELLO", Data("first".utf8)), ("hello", Data("second".utf8)),
                       ("HE-LLO", Data("third".utf8)), ("hello", Data("fourth".utf8))]
        let files = try DictionaryFiles(archive: MDictFixture(entries: entries).data)
        defer { files.cleanup() }
        let archive = try MDictArchive(url: files.mdx)
        var exact = MDictArchive.ReadBudget(records: 2)
        let words = try archive.entries(for: "hello", budget: &exact)
        #expect(try words.map { try archive.text(from: $0.data) } == ["second", "fourth"])
        var normalized = MDictArchive.ReadBudget()
        let fallback = try archive.entries(for: "Hello", budget: &normalized)
        #expect(fallback.map(\.word) == entries.map(\.0))
    }

    @Test
    func rejectsExcessiveDuplicateHeadwordExpansion() async throws {
        let entries = Array(repeating: ("hello", Data("<p>hello</p>".utf8)), count: 1_025)
        let archive = try MDictFixture(entries: entries)
        try await expectInvalidArchive(archive.data)
    }

    @Test
    func boundsSharedRecordBytesBeforeMaterializingDuplicates() async throws {
        let entries = Array(repeating: ("hello", Data(repeating: 65, count: 1_024 * 1_024)), count: 100)
        let archive = try MDictFixture(entries: entries, sharedRecord: true)
        try await expectInvalidArchive(archive.data)
    }

    @Test
    func limitsTotalRecordsAcrossRedirectBranches() async throws {
        let entries = Array(repeating: ("hello", Data("@@@LINK=world".utf8)), count: 16)
            + Array(repeating: ("world", Data("@@@LINK=final".utf8)), count: 16)
            + Array(repeating: ("final", Data("<p>final</p>".utf8)), count: 16)
        let archive = try MDictFixture(entries: entries)
        try await expectInvalidArchive(archive.data)
    }

    @Test
    func followsHeaderCaseAndStripKeyRules() async throws {
        let entries = [("co-operate", Data("<p>cooperate</p>".utf8))]
        let normalized = try DictionaryFiles(archive: MDictFixture(entries: entries).data)
        defer { normalized.cleanup() }
        let matched = try await DictionaryStore().lookup("CO OPERATE", at: normalized.mdx)
        #expect(matched?.html == "<p>cooperate</p>")

        let exact = try DictionaryFiles(archive: MDictFixture(entries: entries, caseSensitive: true, stripKey: false).data)
        defer { exact.cleanup() }
        let store = DictionaryStore()
        let wrongCase = try await store.lookup("CO-OPERATE", at: exact.mdx)
        let wrongPunctuation = try await store.lookup("cooperate", at: exact.mdx)
        let exactMatch = try await store.lookup("co-operate", at: exact.mdx)
        #expect(wrongCase == nil)
        #expect(wrongPunctuation == nil)
        #expect(exactMatch?.html == "<p>cooperate</p>")
    }

    @Test
    func readsUTF16DictionaryKeysAndHTML() async throws {
        let html = "<h1>你好</h1><p>A greeting 👋</p>"
        let archive = try MDictFixture(entries: [("你好", utf16LE(html))], encoding: "UTF-16")
        let files = try DictionaryFiles(archive: archive.data)
        defer { files.cleanup() }

        let entry = try await DictionaryStore().lookup("你好", at: files.mdx)
        #expect(entry?.word == "你好")
        #expect(entry?.html == html)
    }

    @Test
    func readsSingleQuotedHeaderAttributes() async throws {
        let archive = try MDictFixture(entries: [("hello", Data("plain".utf8))])
        var data = archive.data
        let headerEnd = archive.headerChecksumOffset
        for index in stride(from: 4, to: headerEnd, by: 2) where data[index] == 0x22 && data[index + 1] == 0 {
            data[index] = 0x27
        }
        let header = data.subdata(in: 4..<headerEnd)
        data.replaceSubrange(headerEnd..<(headerEnd + 4), with: integerBytes(checksum(header), bigEndian: false))
        let files = try DictionaryFiles(archive: data)
        defer { files.cleanup() }
        #expect(try await DictionaryStore().lookup("hello", at: files.mdx)?.html == "plain")
    }

    @Test
    func resolvesAliasesAndRejectsRedirectLoops() async throws {
        let archive = try MDictFixture(entries: [
            ("greeting", Data("@@@LINK=hello\r\n".utf8)),
            ("hello", Data("<p>hello</p>".utf8)),
            ("loop-a", Data("@@@LINK=loop-b".utf8)),
            ("loop-b", Data("@@@LINK=loop-a".utf8))
        ])
        let files = try DictionaryFiles(archive: archive.data)
        defer { files.cleanup() }
        let store = DictionaryStore()
        let entry = try await store.lookup("greeting", at: files.mdx)
        #expect(entry?.html == "<p>hello</p>")
        do {
            _ = try await store.lookup("loop-a", at: files.mdx)
            Issue.record("A dictionary redirect cycle must throw")
        } catch let error as DictionaryError {
            #expect(error == .redirectLoop)
        }
    }

    @Test
    func readsUTF16ResourceKeysAndPrefersExternalFiles() async throws {
        let archive = try MDictFixture(entries: [("hello", Data("<p>hello</p>".utf8))])
        let files = try DictionaryFiles(archive: archive.data)
        defer { files.cleanup() }
        let audio = Data([0x49, 0x44, 0x33, 0, 0xFF, 0x80])
        let resources = try MDictFixture(entries: [("\\style.css", Data("packed style".utf8))], resource: true)
        try resources.data.write(to: files.directory.appendingPathComponent("fixture.mdd"))
        let volume = try MDictFixture(entries: [("\\audio\\你好 us.mp3", audio)], resource: true)
        try volume.data.write(to: files.directory.appendingPathComponent("fixture.1.mdd"))
        try Data("external style".utf8).write(to: files.directory.appendingPathComponent("style.css"))

        let store = DictionaryStore()
        let entry = try await store.lookup("hello", at: files.mdx)
        let sound = try await store.resource("audio/%E4%BD%A0%E5%A5%BD%20us.mp3", at: files.mdx)
        let style = try await store.resource("style.css", at: files.mdx)
        let missing = try await store.resource("missing.png", at: files.mdx)
        #expect(entry?.html == "<p>hello</p>")
        #expect(sound == audio)
        #expect(style == Data("external style".utf8))
        #expect(missing == nil)
    }

    @Test
    func requiresExplicitMDXFileInsteadOfSearchingDirectories() async throws {
        let archive = try MDictFixture(entries: [("hello", Data("hello".utf8))])
        let files = try DictionaryFiles(archive: archive.data)
        defer { files.cleanup() }
        let directoryWithMDXExtension = files.root.appendingPathComponent("folder.mdx", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryWithMDXExtension, withIntermediateDirectories: true)
        let otherFile = files.directory.appendingPathComponent("fixture.txt")
        try archive.data.write(to: otherFile)
        let store = DictionaryStore()

        for location in [files.root, files.directory, directoryWithMDXExtension, otherFile] {
            do {
                _ = try await store.lookup("hello", at: location)
                Issue.record("Only an explicitly selected MDX file may be opened")
            } catch let error as DictionaryError {
                #expect(error == .dictionaryNotFound)
            }
        }
    }

    @Test
    func invalidatingSelectionReloadsReplacedArchiveAndResourceVolumes() async throws {
        let archive = try MDictFixture(entries: [("hello", Data("original".utf8))])
        let files = try DictionaryFiles(archive: archive.data)
        defer { files.cleanup() }
        let volumeURL = files.directory.appendingPathComponent("fixture.1.mdd")
        try MDictFixture(entries: [("\\audio.mp3", Data("original audio".utf8))], resource: true).data.write(to: volumeURL)
        let store = DictionaryStore()
        #expect(try await store.lookup("hello", at: files.mdx)?.html == "original")
        #expect(try await store.resource("audio.mp3", at: files.mdx) == Data("original audio".utf8))

        try MDictFixture(entries: [("hello", Data("replacement".utf8)), ("world", Data("new word".utf8))]).data.write(to: files.mdx, options: .atomic)
        try MDictFixture(entries: [("\\audio.mp3", Data("replacement audio".utf8))], resource: true).data.write(to: volumeURL, options: .atomic)
        let newVolumeURL = files.directory.appendingPathComponent("fixture.2.mdd")
        try MDictFixture(entries: [("\\new.mp3", Data("new audio".utf8))], resource: true).data.write(to: newVolumeURL)
        #expect(try await store.lookup("world", at: files.mdx) == nil)
        #expect(try await store.resource("new.mp3", at: files.mdx) == nil)

        await store.forgetAllDictionaries()

        #expect(try await store.lookup("hello", at: files.mdx)?.html == "replacement")
        #expect(try await store.lookup("world", at: files.mdx)?.html == "new word")
        #expect(try await store.resource("audio.mp3", at: files.mdx) == Data("replacement audio".utf8))
        #expect(try await store.resource("new.mp3", at: files.mdx) == Data("new audio".utf8))
    }

    @Test
    func rejectsResourceTraversalAndSymlinkEscapes() async throws {
        let archive = try MDictFixture(entries: [("hello", Data("hello".utf8))])
        let files = try DictionaryFiles(archive: archive.data)
        defer { files.cleanup() }
        let secret = files.root.appendingPathComponent("private.txt")
        try Data("outside the selected dictionary".utf8).write(to: secret)
        try FileManager.default.createSymbolicLink(at: files.directory.appendingPathComponent("escape.txt"), withDestinationURL: secret)
        let store = DictionaryStore()
        for path in ["../private.txt", "%2E%2E/private.txt", "..\\private.txt", "escape.txt"] {
            do {
                _ = try await store.resource(path, at: files.mdx)
                Issue.record("Resource path escaped the dictionary folder: \(path)")
            } catch let error as DictionaryError {
                #expect(error == .invalidResourcePath)
            }
        }
    }

    @Test
    func validatesHeaderIndexKeyAndRecordChecksums() async throws {
        let archive = try MDictFixture(entries: [("hello", Data("<p>hello</p>".utf8))])
        for offset in [archive.headerChecksumOffset, archive.keyHeaderOffset + 40, archive.keyIndexChecksumOffset, archive.keyBlockChecksumOffset, archive.recordBlockChecksumOffset] {
            var damaged = archive.data
            damaged[offset] ^= 0x80
            try await expectInvalidArchive(damaged)
        }
    }

    @Test
    func rejectsTruncatedAndImpossibleLengths() async throws {
        let archive = try MDictFixture(entries: [("hello", Data("<p>hello</p>".utf8))])
        try await expectInvalidArchive(Data(archive.data.dropLast()))
        try await expectInvalidArchive(Data(archive.data.prefix(10)))

        var headerLength = archive.data
        headerLength.replaceSubrange(0..<4, with: integerBytes(UInt32.max))
        try await expectInvalidArchive(headerLength)

        var keyCount = archive.data
        keyCount.replaceSubrange(archive.keyHeaderOffset..<(archive.keyHeaderOffset + 8), with: integerBytes(UInt64.max))
        let header = keyCount.subdata(in: archive.keyHeaderOffset..<(archive.keyHeaderOffset + 40))
        keyCount.replaceSubrange((archive.keyHeaderOffset + 40)..<(archive.keyHeaderOffset + 44), with: integerBytes(checksum(header)))
        try await expectInvalidArchive(keyCount)

        var recordIndexLength = archive.data
        recordIndexLength.replaceSubrange((archive.recordHeaderOffset + 16)..<(archive.recordHeaderOffset + 24), with: integerBytes(UInt64.max))
        try await expectInvalidArchive(recordIndexLength)
    }

    @Test
    func reportsUnsupportedFormatsExplicitly() async throws {
        let entries = [("hello", Data("hello".utf8))]
        let variants: [(MDictFixture, DictionaryError)] = [
            (try MDictFixture(entries: entries, version: "3.0"), .unsupportedVersion),
            (try MDictFixture(entries: entries, encrypted: "4"), .encryptedArchive),
            (try MDictFixture(entries: entries, encoding: "SHIFT_JIS"), .unsupportedEncoding)
        ]
        for (archive, expected) in variants {
            try await expectFailure(expected, archive: archive.data)
        }
        let archive = try MDictFixture(entries: entries)
        var unknownCompression = archive.data
        unknownCompression[archive.keyIndexChecksumOffset - 4] = 3
        try await expectFailure(.unsupportedCompression, archive: unknownCompression)
    }

    @Test
    func configuredOxfordDictionaryIncludesHelloAndRecordedAudio() async throws {
        guard let path = ProcessInfo.processInfo.environment["VELLUM_TEST_MDX_PATH"], !path.isEmpty else { return }
        let mdx = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let store = DictionaryStore()
        let entry = try #require(await store.lookup("hello", at: mdx))
        #expect(entry.html.localizedCaseInsensitiveContains("hello"))
        let expression = try NSRegularExpression(pattern: #"sound://([^"'<>]+)"#, options: .caseInsensitive)
        let match = try #require(expression.firstMatch(in: entry.html, range: NSRange(entry.html.startIndex..., in: entry.html)))
        let range = try #require(Range(match.range(at: 1), in: entry.html))
        let audio = try #require(await store.resource(String(entry.html[range]), at: mdx))
        #expect(!audio.isEmpty)
    }

    private func expectInvalidArchive(_ archive: Data) async throws {
        try await expectFailure(.invalidArchive, archive: archive)
    }

    private func expectFailure(_ expected: DictionaryError, archive: Data) async throws {
        let files = try DictionaryFiles(archive: archive)
        defer { files.cleanup() }
        do {
            _ = try await DictionaryStore().lookup("hello", at: files.mdx)
            Issue.record("An invalid dictionary archive must throw \(expected)")
        } catch let error as DictionaryError {
            #expect(error == expected)
        }
    }
}

// Generated independently with writemdict's MDict v2 index encryption.
private func encryptedIndexArchive(_ fixture: MDictFixture, index: Data) throws -> Data {
    let start = fixture.keyIndexChecksumOffset - 4
    let end = fixture.keyBlockChecksumOffset - 4
    #expect(index.count == end - start)
    var data = fixture.data
    data.replaceSubrange(start..<end, with: index)
    return data
}

private struct DictionaryFiles {
    let root: URL
    let directory: URL
    let mdx: URL

    init(archive: Data) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("VellumMDict-\(UUID().uuidString)", isDirectory: true)
        directory = root.appendingPathComponent("dictionary", isDirectory: true)
        mdx = directory.appendingPathComponent("fixture.mdx")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try archive.write(to: mdx)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}

// Synthetic v2 layout: https://github.com/zhansliu/writemdict/blob/master/fileformat.md
struct MDictFixture {
    var data: Data
    let headerChecksumOffset: Int
    let keyHeaderOffset: Int
    let keyIndexChecksumOffset: Int
    let keyBlockChecksumOffset: Int
    let recordHeaderOffset: Int
    let recordBlockChecksumOffset: Int

    init(entries: [(String, Data)], resource: Bool = false, compressed: Bool = true, splitAt: Int? = nil, caseSensitive: Bool = false, stripKey: Bool = true, version: String = "2.0", encrypted: String = "No", encoding: String = "UTF-8", sharedRecord: Bool = false) throws {
        let tag = resource ? "Library_Data" : "Dictionary"
        let xml = "<\(tag) GeneratedByEngineVersion=\"\(version)\" RequiredEngineVersion=\"\(version)\" Encrypted=\"\(encrypted)\" Encoding=\"\(encoding)\" Format=\"Html\" KeyCaseSensitive=\"\(caseSensitive ? "Yes" : "No")\" StripKey=\"\(stripKey ? "Yes" : "No")\" Title=\"Vellum fixture\"/>"
        let header = utf16LE(xml + "\0")
        data = integerBytes(UInt32(header.count)) + header
        headerChecksumOffset = data.count
        data += integerBytes(checksum(header).littleEndian, bigEndian: false)

        var keys = Data()
        var records = Data()
        let wideEncoding = resource || encoding.uppercased().replacingOccurrences(of: "-", with: "") == "UTF16"
        for (word, body) in entries {
            keys += integerBytes(UInt64(sharedRecord ? 0 : records.count))
            keys += wideEncoding ? utf16LE(word + "\0") : Data((word + "\0").utf8)
            if sharedRecord, !records.isEmpty { continue }
            records += body
            if !resource { records += wideEncoding ? Data([0, 0]) : Data([0]) }
        }
        let keyBlock = try packet(keys, compressed: compressed)
        var index = integerBytes(UInt64(entries.count))
        for word in [entries.first?.0 ?? "", entries.last?.0 ?? ""] {
            let encoded = wideEncoding ? utf16LE(word) : Data(word.utf8)
            index += integerBytes(UInt16(wideEncoding ? word.utf16.count : encoded.count))
            index += encoded
            index += wideEncoding ? Data([0, 0]) : Data([0])
        }
        index += integerBytes(UInt64(keyBlock.count))
        index += integerBytes(UInt64(keys.count))
        let indexBlock = try packet(index, compressed: compressed)
        keyHeaderOffset = data.count
        let keyHeader = [UInt64(1), UInt64(entries.count), UInt64(index.count), UInt64(indexBlock.count), UInt64(keyBlock.count)].reduce(into: Data()) { $0 += integerBytes($1) }
        data += keyHeader + integerBytes(checksum(keyHeader))
        keyIndexChecksumOffset = data.count + 4
        data += indexBlock
        keyBlockChecksumOffset = data.count + 4
        data += keyBlock

        let recordParts: [Data]
        if let splitAt {
            recordParts = [Data(records.prefix(splitAt)), Data(records.dropFirst(splitAt))]
        } else {
            recordParts = [records]
        }
        let recordBlocks = try recordParts.map { try packet($0, compressed: compressed) }
        recordHeaderOffset = data.count
        for value in [UInt64(recordBlocks.count), UInt64(entries.count), UInt64(recordBlocks.count * 16), UInt64(recordBlocks.reduce(0) { $0 + $1.count })] {
            data += integerBytes(value)
        }
        for (part, block) in zip(recordParts, recordBlocks) {
            data += integerBytes(UInt64(block.count))
            data += integerBytes(UInt64(part.count))
        }
        recordBlockChecksumOffset = data.count + 4
        for block in recordBlocks { data += block }
    }
}

private func integerBytes<T: FixedWidthInteger>(_ value: T, bigEndian: Bool = true) -> Data {
    var encoded = bigEndian ? value.bigEndian : value
    return withUnsafeBytes(of: &encoded) { Data($0) }
}

private func utf16LE(_ value: String) -> Data {
    value.utf16.reduce(into: Data()) { $0 += integerBytes($1.littleEndian, bigEndian: false) }
}

private func checksum(_ value: Data) -> UInt32 {
    value.withUnsafeBytes { UInt32(adler32(1, $0.bindMemory(to: Bytef.self).baseAddress, uInt(value.count))) }
}

private func packet(_ value: Data, compressed: Bool) throws -> Data {
    var result = Data([compressed ? 2 : 0, 0, 0, 0]) + integerBytes(checksum(value))
    guard compressed else { return result + value }
    var length = compressBound(uLong(value.count))
    var output = Data(count: Int(length))
    let status = output.withUnsafeMutableBytes { destination in
        value.withUnsafeBytes { source in
            compress2(destination.bindMemory(to: Bytef.self).baseAddress, &length, source.bindMemory(to: Bytef.self).baseAddress, uLong(value.count), Z_DEFAULT_COMPRESSION)
        }
    }
    #expect(status == Z_OK)
    output.count = Int(length)
    result += output
    return result
}
