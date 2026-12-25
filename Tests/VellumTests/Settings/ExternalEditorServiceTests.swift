import Foundation
import Testing
@testable import VellumCore

@Suite("External editor")
@MainActor
struct ExternalEditorServiceTests {
    private typealias Application = ExternalEditorService.Application
    private struct Launch: Equatable {
        let id: String
        let request: ExternalEditorService.Request
    }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    private func document(_ name: String = "vellum.conf") throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(name, isDirectory: false)
        try Data("notes".utf8).write(to: url)
        return url.resolvingSymlinksInPath()
    }

    private func launches(
        _ file: URL, editor: ExternalEditor = .system, terminal: ExternalTerminal = .kitty,
        applications: [Application: String], neovim: URL? = nil, failing: String? = nil
    ) async throws -> [Launch] {
        var result: [Launch] = []
        try await ExternalEditorService.open(file, editor: editor, terminal: terminal, language: .chinese, resolve: { candidate in
            guard let id = applications[candidate] else { return nil }
            return (root.appendingPathComponent("\(id).app", isDirectory: true), id)
        }, neovim: { neovim }, launch: { application, request in
            let id = application.deletingPathExtension().lastPathComponent
            result.append(Launch(id: id, request: request))
            if id == failing { throw CocoaError(.fileReadNoPermission) }
        })
        return result
    }

    @Test
    func explicitEditorsOpenTheDocumentEvenWhenADifferentHandlerExists() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try document("reading notes.md")
        let editors: [(ExternalEditor, String)] = [(.code, "com.microsoft.VSCode"), (.zed, "dev.zed.Zed"), (.textedit, "com.apple.TextEdit")]
        for (editor, id) in editors {
            let result = try await launches(file, editor: editor, applications: [.bundle(id): id, .fileHandler(file): "other"])
            #expect(result == [Launch(id: id, request: .document(file))])
        }
    }

    @Test
    func systemPrefersTheFileHandlerThenPlainTextThenTextEdit() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try document()
        let textEdit = "com.apple.TextEdit"
        var applications: [Application: String] = [.fileHandler(file): "reader", .plainTextHandler: "writer", .bundle(textEdit): textEdit]
        let preferred = try await launches(file, applications: applications)
        #expect(preferred == [Launch(id: "reader", request: .document(file))])
        let fallback = try await launches(file, applications: applications, failing: "reader")
        #expect(fallback.map(\.id) == ["reader", "writer"])
        applications[.plainTextHandler] = "reader"
        let duplicate = try await launches(file, applications: applications, failing: "reader")
        #expect(duplicate.map(\.id) == ["reader", textEdit])
        applications[.fileHandler(file)] = "com.abyssskb.vellum.preview"
        applications[.plainTextHandler] = "com.apple.Terminal"
        let safe = try await launches(file, applications: applications)
        #expect(safe == [Launch(id: textEdit, request: .document(file))])
        let missing = try await launches(file, applications: [.plainTextHandler: "writer"])
        #expect(missing == [Launch(id: "writer", request: .document(file))])
    }

    @Test
    func aLinkedScriptIsEditedAsTextInsteadOfDispatchedToItsHandler() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let target = try document("example.command")
        let link = root.appendingPathComponent("vellum.conf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let result = try await launches(link, applications: [.fileHandler(target): "runner", .fileHandler(link): "runner", .plainTextHandler: "writer"])
        #expect(result == [Launch(id: "writer", request: .document(target))])
    }

    @Test
    func neovimReceivesLiteralArgumentsInEachTerminal() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try document("-- $HOME; `cmd` $(whoami) 'quoted' \"notes\" & 100%.md")
        let nvim = root.appendingPathComponent("Home brew/bin/nvim")
        let terminals: [(ExternalTerminal, String, [String])] = [
            (.kitty, "net.kovidgoyal.kitty", []),
            (.ghostty, "com.mitchellh.ghostty", ["-e"]),
            (.wezterm, "com.github.wez.wezterm", ["start", "--always-new-process", "--no-auto-connect", "--domain", "local", "--"])
        ]
        for (terminal, id, prefix) in terminals {
            let result = try await launches(file, editor: .nvim, terminal: terminal, applications: [.bundle(id): id], neovim: nvim)
            let expected = prefix + [nvim.path, "--", file.path]
            #expect(result == [Launch(id: id, request: .terminal(arguments: expected))])
        }
    }

    @Test
    func executableSearchSkipsDirectoriesAndNonExecutablesButAcceptsSymlinks() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = FileManager.default
        let directory = root.appendingPathComponent("nvim", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("nvim", isDirectory: false)
        try Data().write(to: file)
        let binary = try document("binary")
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        let bin = root.appendingPathComponent("local bin", isDirectory: true)
        try manager.createDirectory(at: bin, withIntermediateDirectories: true)
        let nvim = bin.appendingPathComponent("nvim", isDirectory: false)
        try manager.createSymbolicLink(at: nvim, withDestinationURL: binary)
        let path = ":.:\(root.path):\(directory.path):\(bin.path)"
        #expect(ExternalEditorService.findNeovim(in: path) == nvim)
    }

    @Test
    func missingToolsAndExplicitLaunchErrorsAreLocalizedInsteadOfFallingBack() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try document()
        let installed: [Application: String] = [.plainTextHandler: "writer", .bundle("com.apple.TextEdit"): "com.apple.TextEdit"]
        let cases: [(ExternalEditor, URL?, AppText)] = [
            (.code, nil, .externalEditorMissing("Visual Studio Code")),
            (.nvim, nil, .externalEditorMissingNeovim),
            (.nvim, root.appendingPathComponent("nvim"), .externalEditorMissing("kitty"))
        ]
        for (editor, binary, message) in cases {
            do {
                _ = try await launches(file, editor: editor, applications: installed, neovim: binary)
                Issue.record("Missing tool unexpectedly opened the document")
            } catch {
                #expect(error.localizedDescription == AppUILanguage.chinese.text(message))
            }
        }
        do {
            _ = try await launches(file, editor: .textedit, applications: installed, failing: "com.apple.TextEdit")
            Issue.record("Explicit editor launch failure was ignored")
        } catch {
            let reason = CocoaError(.fileReadNoPermission).localizedDescription
            #expect(error.localizedDescription == AppUILanguage.chinese.text(.externalEditorLaunchFailed("com.apple.TextEdit", reason)))
        }
    }

    @Test
    func refusesNonlocalMissingAndNonregularDocuments() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try document()
        let remote = try #require(URL(string: "file://server\(file.path(percentEncoded: true))"))
        let web = try #require(URL(string: "https://example.com/vellum.conf"))
        for invalid in [remote, web, root, root.appendingPathComponent("missing"), URL(filePath: "/dev/null")] {
            do {
                _ = try await launches(invalid, editor: .zed, applications: [.bundle("dev.zed.Zed"): "dev.zed.Zed"])
                Issue.record("Accepted an invalid document")
            } catch {
                #expect(error.localizedDescription == AppUILanguage.chinese.text(.externalEditorUnreadable))
            }
        }
    }
}
