import Foundation
import Testing
@testable import VellumCore

@Suite("Settings file")
@MainActor
struct SettingsFileTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var url: URL { root.appendingPathComponent("vellum.conf") }

    @Test
    func onlyProductionUsesTheDotfile() {
        let manager = FileManager.default
        let production = manager.homeDirectoryForCurrentUser.appendingPathComponent(".config/vellum/vellum.conf", isDirectory: false)
        let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #expect(SettingsFile.defaultURL(bundleID: "com.abyssskb.vellum") == production)
        let testID = "com.abyssskb.vellum.\(UUID())"
        #expect(SettingsFile.defaultURL(bundleID: testID) == support.appendingPathComponent("\(testID)/vellum.conf", isDirectory: false))
        #expect(SettingsFile.defaultURL(bundleID: nil) == support.appendingPathComponent("VellumDebug/vellum.conf", isDirectory: false))
    }

    @Test
    func conflictsPreserveNewDeletedAndByteDistinctFiles() throws {
        let file = SettingsFile(url: url)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try file.read() == nil)
        try file.write("", replacing: nil)
        #expect(try file.read() == "")
        #expect(throws: SettingsFile.Failure.conflict) { try file.write("first", replacing: nil) }
        try file.write("# café\r\n", replacing: "")
        let external = "# cafe\u{301}\r\n"
        try Data(external.utf8).write(to: url, options: .atomic)
        #expect(throws: SettingsFile.Failure.conflict) { try file.write("second", replacing: "# café\r\n") }
        #expect(try Data(contentsOf: url).elementsEqual(external.utf8))
        try FileManager.default.removeItem(at: url)
        #expect(throws: SettingsFile.Failure.conflict) { try file.write("third", replacing: external) }
        #expect(try file.read() == nil)
    }

    @Test
    func refusesInvalidEncodingDirectoriesAndOversizeFiles() throws {
        let file = SettingsFile(url: url)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: (any Error).self) { try SettingsFile(url: root).read() }
        try Data([0xff]).write(to: url)
        #expect(throws: CocoaError.self) { try file.read() }
        #expect(throws: SettingsFile.Failure.conflict) { try file.write("", replacing: nil) }
        #expect(try Data(contentsOf: url) == Data([0xff]))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 32 << 20)
        try handle.close()
        #expect(throws: CocoaError.self) { try file.read() }
    }

    @Test
    func createsAndAtomicallyReplacesTheTargetOfARelativeLink() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let link = "dotfiles/reader.conf"
        let target = root.appendingPathComponent(link)
        try manager.createSymbolicLink(atPath: url.path, withDestinationPath: link)
        let file = SettingsFile(url: url)
        #expect(try file.read() == nil)
        try file.write("before", replacing: nil)
        try manager.setAttributes([.posixPermissions: 0o640], ofItemAtPath: target.path)
        let original = try FileHandle(forReadingFrom: target)
        defer { try? original.close() }
        let updated = "\u{feff}# 中文\nlanguage en\n"
        try file.write(updated, replacing: "before")
        #expect(try manager.destinationOfSymbolicLink(atPath: url.path) == link)
        #expect(try original.readToEnd() == Data("before".utf8))
        #expect(try Data(contentsOf: target) == Data(updated.utf8))
        #expect(try file.read() == updated)
        let attributes = try manager.attributesOfItem(atPath: target.path)
        #expect(attributes[.posixPermissions] as? Int == 0o640)
    }

    @Test
    func observesReplacementInPlaceWritesAndReappearanceThroughALink() async throws {
        let manager = FileManager.default
        let target = root.appendingPathComponent("dotfiles/settings/reader.conf")
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        try Data("first".utf8).write(to: target)
        try manager.createSymbolicLink(at: url, withDestinationURL: target)
        let file = SettingsFile(url: url)
        var latest = try file.read()
        file.observe { [weak file] in latest = try? file?.read() }
        defer { file.stopObserving() }

        try Data("other".utf8).write(to: target, options: .atomic)
        try await waitForTestCondition("Read the replacement target") { latest == "other" }
        let handle = try FileHandle(forWritingTo: target)
        try handle.write(contentsOf: Data("third".utf8))
        try handle.close()
        try await waitForTestCondition("Read an in-place edit on the new inode") { latest == "third" }
        try manager.removeItem(at: target.deletingLastPathComponent())
        try await waitForTestCondition("Notice the missing target") { latest == nil }
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: false)
        try Data("back".utf8).write(to: target)
        try await waitForTestCondition("Read the recreated target") { latest == "back" }
    }
}
