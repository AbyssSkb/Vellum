import AppKit
import UniformTypeIdentifiers

enum ExternalEditor: String, CaseIterable, Sendable {
    case system, nvim, code, zed, textedit
}

enum ExternalTerminal: String, CaseIterable, Sendable {
    case kitty, ghostty, wezterm

    fileprivate var bundleID: String {
        switch self {
        case .kitty: "net.kovidgoyal.kitty"
        case .ghostty: "com.mitchellh.ghostty"
        case .wezterm: "com.github.wez.wezterm"
        }
    }

    fileprivate var name: String {
        switch self {
        case .kitty: "kitty"
        case .ghostty: "Ghostty"
        case .wezterm: "WezTerm"
        }
    }

    fileprivate func arguments(nvim: URL, file: URL) -> [String] {
        let command = [nvim.path, "--", file.path]
        switch self {
        case .kitty: return command
        case .ghostty: return ["-e"] + command
        case .wezterm: return ["start", "--always-new-process", "--no-auto-connect", "--domain", "local", "--"] + command
        }
    }
}

@MainActor
enum ExternalEditorService {
    enum Application: Hashable {
        case fileHandler(URL)
        case plainTextHandler
        case bundle(String)
    }

    enum Request: Equatable {
        case document(URL)
        case terminal(arguments: [String])
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func open(_ url: URL, editor: ExternalEditor, terminal: ExternalTerminal, language: AppUILanguage) async throws {
        try await open(url, editor: editor, terminal: terminal, language: language, resolve: application, neovim: {
            findNeovim(in: ProcessInfo.processInfo.environment["PATH"] ?? "")
        }, launch: launch)
    }

    static func open(
        _ url: URL, editor: ExternalEditor, terminal: ExternalTerminal, language: AppUILanguage,
        resolve: @MainActor (Application) -> (url: URL, id: String)?,
        neovim: @MainActor () -> URL?,
        launch: @MainActor (URL, Request) async throws -> Void
    ) async throws {
        guard let file = readableFile(url) else {
            throw Failure(message: language.text(.externalEditorUnreadable))
        }
        var candidates: [Application] = []
        var request = Request.document(file)
        let required: (id: String, name: String)
        switch editor {
        case .system:
            // A symlinked dotfile can point at a script. Never ask its script handler to open it.
            if ["conf", "md", "markdown", "txt"].contains(file.pathExtension.lowercased()),
               !FileManager.default.isExecutableFile(atPath: file.path) {
                candidates.append(.fileHandler(file))
            }
            candidates.append(.plainTextHandler)
            fallthrough
        case .textedit:
            required = ("com.apple.TextEdit", "TextEdit")
        case .code:
            required = ("com.microsoft.VSCode", "Visual Studio Code")
        case .zed:
            required = ("dev.zed.Zed", "Zed")
        case .nvim:
            guard let nvim = neovim() else {
                throw Failure(message: language.text(.externalEditorMissingNeovim))
            }
            required = (terminal.bundleID, terminal.name)
            request = .terminal(arguments: terminal.arguments(nvim: nvim, file: file))
        }
        candidates.append(.bundle(required.id))

        var attempted = Set<String>()
        var failure: Failure?
        for candidate in candidates {
            guard let app = resolve(candidate) else { continue }
            if editor == .system {
                guard isDocumentHandler(app.id), attempted.insert(app.id).inserted else { continue }
            }
            do {
                try await launch(app.url, request)
                return
            } catch {
                let name = app.url.deletingPathExtension().lastPathComponent
                failure = Failure(message: language.text(.externalEditorLaunchFailed(name, error.localizedDescription)))
            }
        }
        throw failure ?? Failure(message: language.text(.externalEditorMissing(required.name)))
    }

    private static func readableFile(_ url: URL) -> URL? {
        guard url.isFileURL, [nil, "", "localhost"].contains(url.host()),
              url.path.hasPrefix("/"), !url.path.contains("\0") else { return nil }
        let file = url.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isReadableKey, .isAliasFileKey, .volumeIsLocalKey]
        guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
              values.isReadable == true, values.isAliasFile != true, values.volumeIsLocal == true else { return nil }
        return file
    }

    private static func isDocumentHandler(_ id: String) -> Bool {
        id != Bundle.main.bundleIdentifier && id != "com.abyssskb.vellum" && !id.hasPrefix("com.abyssskb.vellum.")
            && id != "com.apple.Terminal" && id != "com.googlecode.iterm2"
            && !ExternalTerminal.allCases.contains { $0.bundleID == id }
    }

    static func findNeovim(in path: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let directories = path.components(separatedBy: ":") + ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "\(home)/.local/bin"]
        for directory in directories where directory.hasPrefix("/") {
            let url = URL(filePath: directory, directoryHint: .isDirectory).appending(component: "nvim", directoryHint: .notDirectory)
            guard FileManager.default.isExecutableFile(atPath: url.path),
                  (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            return url
        }
        return nil
    }

    private static func application(_ candidate: Application) -> (url: URL, id: String)? {
        let workspace = NSWorkspace.shared
        let url = switch candidate {
        case .fileHandler(let file): workspace.urlForApplication(toOpen: file)
        case .plainTextHandler: workspace.urlForApplication(toOpen: UTType.plainText)
        case .bundle(let id): workspace.urlForApplication(withBundleIdentifier: id)
        }
        guard let url, let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        if case .bundle(let expected) = candidate, id != expected { return nil }
        return (url, id)
    }

    private static func launch(_ application: URL, request: Request) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.promptsUserIfNeeded = false
        configuration.addsToRecentItems = false
        switch request {
        case .document(let file):
            _ = try await NSWorkspace.shared.open([file], withApplicationAt: application, configuration: configuration)
        case .terminal(let arguments):
            // Launch Services ignores argv when it reuses an existing process.
            configuration.createsNewApplicationInstance = true
            configuration.arguments = arguments
            _ = try await NSWorkspace.shared.openApplication(at: application, configuration: configuration)
        }
    }
}
