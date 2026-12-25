import AppKit
import Combine

/// Defaults own simple options until a configuration file exists. Only publish validated
/// snapshots; provider profiles, credentials and dictionary resources are never serialized.
@MainActor
final class SettingsConfiguration {
    static let shared = SettingsConfiguration(defaults: .standard, file: SettingsFile(url: SettingsFile.defaultURL()), applyTheme: true)
    let file: SettingsFile
    let preferences: SettingsPreferences
    let prompts: SettingsPrompts
    let changes = PassthroughSubject<Void, Never>()
    private(set) var source: SettingsSource?
    private(set) var issue: SettingsIssue?
    var theme: SettingsTheme { themeDocument?.theme ?? .standard }
    private var themeDocument: SettingsTheme.Document?
    private var themeFile: SettingsFile?
    private let applyTheme: Bool
    private var language: AppUILanguage { .saved(in: preferences.defaults) }
    var keyBindings: ReaderKeyBindings { source?.bindings ?? ReaderKeyBindings() }
    var diagnostic: String? { issue?.message ?? prompts.issue }
    var editor: ExternalEditor { ExternalEditor(rawValue: preferences.value(.editor)) ?? .system }
    var terminal: ExternalTerminal { ExternalTerminal(rawValue: preferences.value(.terminal)) ?? .kitty }

    init(defaults: UserDefaults, file: SettingsFile, applyTheme: Bool = false) {
        self.file = file
        self.applyTheme = applyTheme
        preferences = SettingsPreferences(defaults: defaults)
        prompts = SettingsPrompts(directory: file.url.deletingLastPathComponent(), defaults: defaults)
        preferences.configuration = self
        prompts.onChange = { [weak self] in self?.changes.send() }
        file.observe { [weak self] in self?.reload() }
        reload()
    }

    /// Opening the advanced editor materializes current preferences, or opens a broken file for repair.
    func prepareForEditing() throws -> URL {
        if !FileManager.default.fileExists(atPath: file.url.path) {
            let contents = SettingsTemplate(preferences: preferences).make(bindings: keyBindings)
            do { try file.write(contents, replacing: nil) } catch { throw diagnostic(error) }
        }
        reload()
        return file.url
    }

    func reload() {
        do {
            let loaded: SettingsSource?
            let unchanged: Bool
            if let contents = try file.read() {
                unchanged = source?.text.utf8.elementsEqual(contents.utf8) == true
                loaded = try unchanged ? source : SettingsSource(contents, using: preferences)
            } else {
                guard source == nil else { throw SettingsIssue(message: language.text(.configRemoved)) }
                unchanged = true
                loaded = nil
            }

            // Watch even a missing or broken theme so repairing it alone can commit the pending file.
            let target = try themeTarget(themeName(in: loaded))
            watchTheme(target)
            let document = try target.map { try loadTheme($0) }
            guard !unchanged || issue != nil || document?.theme != themeDocument?.theme else {
                // A comment-only change is still the new base for the next write.
                themeDocument = document
                return
            }
            apply(loaded, theme: document)
        } catch {
            let failure = diagnostic(error)
            guard failure.message != issue?.message else { return }
            issue = failure
            changes.send()
        }
    }

    func set(_ option: SettingOption, value: String) throws {
        if let issue, option != .theme { throw issue }
        if let reason = SettingsSource.invalidValue(value, for: option, using: preferences, language: language) {
            throw SettingsIssue(message: language.text(reason))
        }
        if let source {
            guard source.values[option] != value || issue != nil else { return }
            try save(source.replacing(option, with: value))
        } else {
            guard preferences.value(option) != value || issue != nil else { return }
            try save(nil, defaults: [option: value])
        }
    }

    func selectHighlight(_ color: HighlightColor) throws {
        try set(.highlight, value: color.rawValue)
    }

    func setMapping(_ key: String, target: String?) throws {
        if let issue { throw issue }
        // Validate the two fields independently of surrounding file text: no extra tokens or lines.
        var mapping = ReaderKeyBindings()
        let command = target ?? ReaderKeyBindings.disabled
        guard (try? mapping.add("\(key) \(command)", line: 0, language: language)) != nil,
              mapping.mappings[key] == command else { throw SettingsIssue(message: language.text(.configInvalidMap)) }
        guard keyBindings.mappings[key] != target else { return }
        if let source {
            try save(source.replacingMapping(key, target: target))
        } else {
            try save(SettingsTemplate(preferences: preferences).make(bindings: mapping))
        }
    }

    private func save(_ contents: String?, defaults: [SettingOption: String] = [:]) throws {
        do {
            let updated = try contents.map { try SettingsSource($0, using: preferences) }
            let name = defaults[.theme] ?? themeName(in: updated)
            let target = try themeTarget(name)
            let document: SettingsTheme.Document?
            if let target, target === themeFile, issue == nil {
                do { try target.checkUnchanged(themeDocument?.text) }
                catch { throw themeDiagnostic(error, file: target) }
                document = themeDocument
            } else if let target {
                if name == "custom" {
                    try file.checkUnchanged(source?.text)
                    try createThemeIfMissing(target)
                }
                document = try loadTheme(target)
            } else {
                document = nil
            }

            if let contents {
                try file.write(contents, replacing: source?.text)
            } else {
                try file.checkUnchanged(nil)
            }
            watchTheme(target)
            apply(updated, defaults: defaults, theme: document)
        } catch { throw diagnostic(error) }
    }

    private func apply(_ updated: SettingsSource?, defaults: [SettingOption: String] = [:], theme document: SettingsTheme.Document?) {
        source = updated
        themeDocument = document
        if applyTheme { theme.apply() }
        issue = nil
        preferences.applyConfiguration(updated?.values ?? defaults, resetOmitted: updated != nil)
        changes.send()
    }

    private var themesDirectory: URL {
        file.url.deletingLastPathComponent().appending(component: "themes", directoryHint: .isDirectory)
    }

    func themeNames() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: themesDirectory.path)) ?? []
        let names = files.compactMap { filename -> String? in
            guard filename.hasSuffix(".conf") else { return nil }
            let name = String(filename.dropLast(5))
            guard name != "default", name != "custom", let target = try? themeTarget(name),
                  (try? loadTheme(target)) != nil else { return nil }
            return name
        }
        return ["default", "custom"] + names.sorted()
    }

    private func themeName(in source: SettingsSource?) -> String {
        guard let source else { return preferences.value(.theme) }
        return source.values[.theme] ?? "default"
    }

    private func themeTarget(_ name: String) throws -> SettingsFile? {
        guard name != "default" else { return nil }
        guard SettingsTheme.validName(name) else { throw SettingsIssue(message: language.text(.configInvalidTheme)) }
        let url = themesDirectory.appending(component: "\(name).conf", directoryHint: .notDirectory)
        if let themeFile, themeFile.url == url { return themeFile }
        return SettingsFile(url: url)
    }

    private func watchTheme(_ target: SettingsFile?) {
        guard target !== themeFile else { return }
        themeFile = target
        target?.observe { [weak self] in self?.reload() }
    }

    private func loadTheme(_ target: SettingsFile) throws -> SettingsTheme.Document {
        do {
            guard let text = try target.read() else {
                let name = target.url.deletingPathExtension().lastPathComponent
                throw SettingsIssue(message: language.text(.configMissingTheme(name)))
            }
            if let themeDocument, themeDocument.text.utf8.elementsEqual(text.utf8) { return themeDocument }
            return try SettingsTheme.Document(text, language: language)
        } catch { throw themeDiagnostic(error, file: target) }
    }

    private func themeDiagnostic(_ error: Error, file: SettingsFile) -> SettingsIssue {
        if let issue = error as? SettingsIssue, issue.line == nil { return issue }
        let message = error is SettingsFile.Failure ? language.text(.configConflict) : error.localizedDescription
        return SettingsIssue(line: (error as? SettingsIssue)?.line, message: "themes/\(file.url.lastPathComponent): \(message)")
    }

    private func createThemeIfMissing(_ target: SettingsFile) throws {
        guard !FileManager.default.fileExists(atPath: target.url.path) else { return }
        do {
            try target.write("# " + language.text(.configThemeHint) + "\n\n" + SettingsTheme.template, replacing: nil)
        } catch { throw themeDiagnostic(error, file: target) }
    }

    func prepareThemeForEditing() throws -> URL {
        let target = themeFile ?? SettingsFile(url: themesDirectory.appending(component: "custom.conf", directoryHint: .notDirectory))
        try createThemeIfMissing(target)
        if themeFile != nil { reload() }
        return target.url
    }

    func setThemeColor(_ key: SettingsTheme.Key, color: NSColor) throws {
        guard let rgb = color.usingColorSpace(.sRGB) else {
            throw SettingsIssue(message: language.text(.themeExpectedColor(key.definition.name)))
        }
        try editColors { $0.replacing(key, with: VellumColors.cssHex(rgb)) }
    }

    func resetThemeColors() throws {
        try editColors { $0.resettingColors() }
    }

    private func editColors(_ update: (SettingsTheme.Document) -> String) throws {
        if let issue { throw issue }
        guard let themeFile, let themeDocument else { throw SettingsIssue(message: language.text(.configReadOnlyTheme)) }
        do { try file.checkUnchanged(source?.text) } catch { throw diagnostic(error) }
        let text = update(themeDocument)
        do {
            if text.utf8.elementsEqual(themeDocument.text.utf8) {
                try themeFile.checkUnchanged(themeDocument.text)
                return
            }
            let updated = try SettingsTheme.Document(text, language: language)
            try themeFile.write(text, replacing: themeDocument.text)
            self.themeDocument = updated
            if applyTheme { theme.apply() }
            changes.send()
        } catch { throw themeDiagnostic(error, file: themeFile) }
    }

    func open(_ url: URL) async throws {
        try await ExternalEditorService.open(url, editor: editor, terminal: terminal, language: language)
    }

    func edit(theme: Bool = false) {
        Task {
            do {
                let url = try theme ? prepareThemeForEditing() : prepareForEditing()
                do { try await open(url) } catch {
                    guard editor != .textedit else { throw error }
                    let alert = NSAlert()
                    alert.messageText = error.localizedDescription
                    alert.addButton(withTitle: language.text(.configOpenTextEdit))
                    alert.addButton(withTitle: language.text(.cancel))
                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                    try await ExternalEditorService.open(url, editor: .textedit, terminal: terminal, language: language)
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    func reveal() {
        if FileManager.default.fileExists(atPath: file.url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([file.url])
        } else {
            let directory = file.url.deletingLastPathComponent()
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                NSWorkspace.shared.open(directory)
            } catch { NSAlert(error: error).runModal() }
        }
    }

    private func diagnostic(_ error: Error) -> SettingsIssue {
        if let issue = error as? SettingsIssue { return issue }
        if case SettingsFile.Failure.conflict = error { return SettingsIssue(message: language.text(.configConflict)) }
        return SettingsIssue(message: language.text(.configFileError(error.localizedDescription)))
    }
}
