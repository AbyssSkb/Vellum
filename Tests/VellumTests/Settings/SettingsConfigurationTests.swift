import AppKit
import Testing
@testable import VellumCore

@MainActor
struct ConfigurationFixture {
    let preferences: TestPreferences
    let file: SettingsFile
    let configuration: SettingsConfiguration
    var defaults: UserDefaults { preferences.defaults }

    init(language: AppUILanguage = .english, contents: String? = nil) throws {
        let prefs = try TestPreferences()
        preferences = prefs
        prefs.defaults.set(language.rawValue, forKey: AppPreferenceKeys.appLanguage)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(prefs.suiteName, isDirectory: true)
        file = SettingsFile(url: root.appendingPathComponent("vellum.conf"))
        if let contents { try file.write(contents, replacing: nil) }
        configuration = SettingsConfiguration(defaults: prefs.defaults, file: file)
    }

    func cleanup() {
        file.stopObserving()
        try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent())
        preferences.cleanup()
    }
}

@Suite("Configuration document", .serialized)
@MainActor
struct SettingsConfigurationTests {
    @Test(arguments: AppUILanguage.allCases)
    func firstOpenPreservesPreferencesWithoutSerializingSensitiveFields(_ language: AppUILanguage) throws {
        let f = try ConfigurationFixture(language: language)
        defer { f.cleanup() }
        #expect(try f.file.read() == nil)
        f.defaults.set(DoubleClickActionPreference.ai.rawValue, forKey: AppPreferenceKeys.doubleClickAction)
        f.defaults.set("fitPage", forKey: AppPreferenceKeys.openFileZoomBehavior)
        AppPreferences.setDictionaryLocations([URL(fileURLWithPath: "/private-location/dict.mdx", isDirectory: false)], in: f.defaults)
        f.defaults.set("private-key", forKey: AISettingsKeys.apiKey)
        f.defaults.set("private-template", forKey: AIPromptProfile.explanation.promptTemplateKey)
        let before = f.defaults.persistentDomain(forName: f.preferences.suiteName) as NSDictionary?
        let url = try f.configuration.prepareForEditing()
        let source = try SettingsSource(String(contentsOf: url, encoding: .utf8), using: f.configuration.preferences)
        #expect(source.values[.zoom] == "page")
        #expect(source.values[.doubleClick] == "ai")
        #expect(source.text.contains(language.text(.fitWidth)))
        #expect(source.text.contains(language.text(.fitPage)))
        #expect(!source.text.contains("private-"))
        #expect((f.defaults.persistentDomain(forName: f.preferences.suiteName) as NSDictionary?) == before)
    }

    @Test(arguments: ["zoom invalid", "zoom page\nzoom width", "zoom", "api.key hidden-value",
                      "chat.provider anthropic", "openmode current # extra", "theme ../bad", "theme /escape",
                      "editor sh -c hidden-value", "terminal unknown", "map a none\nmap a gg", "map x not-a-command"])
    func invalidFilesApplyNothingAndIdentifyTheOffendingLine(_ bad: String) throws {
        let original = "restore false\nzoom width\n"
        let f = try ConfigurationFixture(contents: original)
        defer { f.cleanup() }
        let changed = "# a\r\nrestore true\r\n" + bad + "\r\n"
        let index = bad.contains("\n") ? 3 : 2
        try f.file.write(changed, replacing: original)
        let forRepair = try f.configuration.prepareForEditing()
        #expect(forRepair == f.file.url)
        #expect(f.configuration.source?.text == original)
        #expect(f.configuration.issue?.line == index)
        #expect(f.configuration.issue?.message.contains("hidden-value") == false)
        #expect(!AppPreferences.restoresPreviousTabs(in: f.defaults))
        #expect(AppPreferences.openFileZoomBehavior(in: f.defaults) == .fitWidth)
        #expect(try f.file.read() == changed)
    }

    @Test
    func omittedAssignmentsResetAndInvalidExternalReloadKeepsTheLastValidSnapshot() async throws {
        let original = "restore true\nzoom page\n"
        let f = try ConfigurationFixture(contents: original)
        defer { f.cleanup() }
        #expect(AppPreferences.restoresPreviousTabs(in: f.defaults))
        #expect(AppPreferences.openFileZoomBehavior(in: f.defaults) == .fitPage)
        let bad = "restore false\nzoom broken\n"
        try Data(bad.utf8).write(to: f.file.url, options: .atomic)
        try await waitForTestCondition("A broken external edit is diagnosed") { f.configuration.issue?.line == 1 }
        #expect(AppPreferences.restoresPreviousTabs(in: f.defaults))
        #expect(AppPreferences.openFileZoomBehavior(in: f.defaults) == .fitPage)
        try Data("# restore true\n# zoom page\n".utf8).write(to: f.file.url, options: .atomic)
        try await waitForTestCondition("Commenting out fields restores defaults") { f.configuration.issue == nil }
        #expect(!AppPreferences.restoresPreviousTabs(in: f.defaults))
        #expect(AppPreferences.openFileZoomBehavior(in: f.defaults) == .fitWidth)
    }

    @Test
    func ordinaryEditsStayInDefaultsAndTheFirstMappingCarriesThemForward() throws {
        let f = try ConfigurationFixture()
        defer { f.cleanup() }
        let config = f.configuration
        f.defaults.set("private-key", forKey: AISettingsKeys.apiKey)
        let dictionary = URL(fileURLWithPath: "/private-dictionary", isDirectory: false)
        AppPreferences.setDictionaryLocations([dictionary], in: f.defaults)
        try config.set(.restore, value: "true")
        try config.set(.zoom, value: "page")
        try config.set(.highlight, value: "purple")
        try config.set(.language, value: "zh")
        try config.setMapping("q", target: nil)
        #expect(try f.file.read() == nil)
        #expect(AppPreferences.restoresPreviousTabs(in: f.defaults))
        #expect(AppPreferences.openFileZoomBehavior(in: f.defaults) == .fitPage)
        #expect(AppUILanguage.saved(in: f.defaults) == .chinese)
        #expect(config.preferences.value(.highlight) == "purple")

        try config.setMapping("q", target: "gg")
        let contents = try #require(try f.file.read())
        let saved = try SettingsSource(contents, using: config.preferences)
        #expect(saved.bindings.mappings == ["q": "gg"])
        #expect(saved.values[.language] == "zh")
        #expect(saved.values[.restore] == "true")
        #expect(saved.values[.highlight] == "purple")
        #expect(saved.values[.zoom] == "page")
        #expect(!contents.contains("private-"))
        #expect(f.defaults.string(forKey: AISettingsKeys.apiKey) == "private-key")
        #expect(AppPreferences.dictionaryLocations(in: f.defaults) == [dictionary])
    }

    @Test
    func directEditsRejectExtraAssignmentsAndNewlyAppearedFiles() throws {
        let f = try ConfigurationFixture()
        defer { f.cleanup() }
        let config = f.configuration
        #expect(throws: SettingsIssue.self) { try config.set(.restore, value: "yes") }
        #expect(throws: SettingsIssue.self) { try config.set(.zoom, value: "page\nrestore true") }
        #expect(throws: SettingsIssue.self) { try config.set(.conversationModel, value: "private") }
        #expect(throws: SettingsIssue.self) { try config.set(.theme, value: "../bad") }
        #expect(throws: SettingsIssue.self) { try config.setMapping("2", target: "gg") }
        #expect(throws: SettingsIssue.self) { try config.setMapping("q", target: "gg\nrestore true") }
        #expect(throws: SettingsIssue.self) { try config.setMapping("q\n", target: "x") }
        #expect(try f.file.read() == nil)
        let external = "zoom invalid\n"
        try f.file.write(external, replacing: nil)
        #expect(throws: SettingsIssue.self) { try config.set(.restore, value: "true") }
        #expect(throws: SettingsIssue.self) { try config.setMapping("q", target: "x") }
        config.reload()
        #expect(config.issue?.line == 0)
        #expect(throws: SettingsIssue.self) { try config.set(.zoom, value: "page") }
        #expect(try f.file.read() == external)
        #expect(!AppPreferences.restoresPreviousTabs(in: f.defaults))
        #expect(AppPreferences.openFileZoomBehavior(in: f.defaults) == .fitWidth)
    }

    @Test
    func optionsAndMappingsPatchOnlyTheirOwnTokensAndLines() throws {
        let prefix = "\u{feff}# zoom page; map q x 𠮷\r\n"
        let original = prefix + " \tmap  q\tx  \r\nmap Q none\r\n  zoom\t page  "
        let f = try ConfigurationFixture(contents: original)
        defer { f.cleanup() }
        let config = f.configuration
        try config.set(.zoom, value: "width")
        try config.setMapping("q", target: "gg")
        #expect(try f.file.read() == prefix + " \tmap  q\tgg  \r\nmap Q none\r\n  zoom\t width  ")
        try config.setMapping("q", target: nil)
        try config.setMapping("中", target: "none")
        try config.set(.restore, value: "true")
        let patched = prefix + "map Q none\r\n  zoom\t width  \r\nmap 中 none\r\nrestore true\r\n"
        #expect(try f.file.read() == patched)
        #expect(config.keyBindings.mappings == ["Q": "none", "中": "none"])
        let external = "# changed\r\n" + patched
        try f.file.write(external, replacing: patched)
        #expect(throws: SettingsIssue.self) { try config.setMapping("Q", target: nil) }
        #expect(try f.file.read() == external)
        #expect(config.keyBindings.mappings["Q"] == "none")
    }

    @Test
    func highlightingFollowsOnlyItsOwnSettingsAndAppliesInEditOrder() async throws {
        let first = try ConfigurationFixture(contents: "highlight green\n")
        defer { first.cleanup() }
        let second = try ConfigurationFixture(contents: "highlight pink\n")
        defer { second.cleanup() }
        func reader(_ f: ConfigurationFixture) -> AppState {
            AppState(sessionDefaults: f.defaults, keyboardController: KeyboardController(
                installsKeyMonitor: false, notificationCenter: NotificationCenter()), configuration: f.configuration)
        }
        let left = reader(first), right = reader(second)
        try first.configuration.set(.highlight, value: "purple")
        #expect(left.selectedHighlightColor == .purple)
        left.selectHighlightColor(.cyan, preserveFocus: true)
        try second.configuration.set(.highlight, value: "yellow")
        await nextTestMainQueueTurn()
        #expect(left.selectedHighlightColor == .cyan)
        #expect(right.selectedHighlightColor == .yellow)

        try first.file.write("zoom page\n", replacing: "highlight cyan\n")
        first.configuration.reload()
        #expect(left.selectedHighlightColor == .yellow)
    }

    @Test
    func toolbarEditsOnlyTheHighlightTokenAndConflictsDoNotOverwriteOtherEditors() throws {
        let original = "\u{feff}# personal notes 𠮷\r\n  highlight\t yellow   \r\nzoom page"
        let f = try ConfigurationFixture(contents: original)
        defer { f.cleanup() }
        let state = AppState(sessionDefaults: f.defaults, keyboardController: KeyboardController(
            installsKeyMonitor: false, notificationCenter: NotificationCenter()), configuration: f.configuration)
        state.selectHighlightColor(.purple, preserveFocus: true)
        let patched = original.replacingOccurrences(of: "yellow", with: "purple")
        #expect(try f.file.read() == patched)
        #expect(f.configuration.preferences.value(.highlight) == "purple")
        let other = "# external\nhighlight cyan\n"
        try Data(other.utf8).write(to: f.file.url, options: .atomic)
        #expect(throws: SettingsIssue.self) { try f.configuration.set(.highlight, value: "yellow") }
        #expect(try f.file.read() == other)
        #expect(f.configuration.preferences.value(.highlight) == "purple")
    }

    @Test
    func changingTheInterfaceLanguageNeverRewritesEditorOwnedCommentsOrLineEndings() throws {
        let f = try ConfigurationFixture()
        defer { f.cleanup() }
        let url = try f.configuration.prepareForEditing()
        let file = "# Open File Zoom\r\nzoom page\r\nlanguage zh\r\n# My note: zoom page\r\n"
        try Data(file.utf8).write(to: url, options: .atomic)
        f.configuration.reload()
        #expect(AppUILanguage.saved(in: f.defaults) == .chinese)
        #expect(try Data(contentsOf: url) == Data(file.utf8))
    }

    @Test
    func activatingAMissingThemeWaitsForItsFileAndValidatesItWithAllReaderSettings() async throws {
        let base = "editor system\nmap q x\nzoom width\n"
        let f = try ConfigurationFixture(contents: base)
        defer { f.cleanup() }
        let keyboard = KeyboardController(installsKeyMonitor: false, notificationCenter: NotificationCenter())
        let state = AppState(sessionDefaults: f.defaults, keyboardController: keyboard, configuration: f.configuration)
        defer { withExtendedLifetime(state) {} }
        #expect(keyboard.keyBindings.mappings["q"] == "x")
        let next = "editor nvim\nterminal ghostty\ntheme night\nmap q gg\nzoom page\n"
        try f.file.write(next, replacing: base)
        SettingsNavigation(configuration: f.configuration).reloadConfiguration()
        #expect(f.configuration.issue?.message.contains("themes/night.conf") == true)
        #expect(f.configuration.editor == .system)
        #expect(keyboard.keyBindings.mappings["q"] == "x")
        #expect(AppPreferences.openFileZoomBehavior(in: f.defaults) == .fitWidth)
        let url = try f.configuration.prepareThemeForEditing()
        #expect(url.lastPathComponent == "night.conf")
        #expect(f.configuration.issue == nil)
        #expect(f.configuration.terminal == .ghostty)
        #expect(f.configuration.editor == .nvim)
        #expect(keyboard.keyBindings.mappings["q"] == "gg")
        #expect(AppPreferences.openFileZoomBehavior(in: f.defaults) == .fitPage)
        let custom = "background #010203\nblue #111222\n"
        try Data(custom.utf8).write(to: url, options: .atomic)
        let theme = try SettingsTheme.parse(custom, language: .english)
        try await waitForTestCondition("The theme can reload without touching vellum.conf") { f.configuration.theme == theme }
        try Data("# accent\nblue bad\n".utf8).write(to: url, options: .atomic)
        try await waitForTestCondition("Malformed palette identifies its own file and line") { f.configuration.issue?.line == 1 }
        #expect(f.configuration.issue?.message.contains("themes/night.conf") == true)
        #expect(f.configuration.theme == theme)
        try f.file.write("theme default\n", replacing: next)
        try await waitForTestCondition("Removing a mapping and restoring the default palette takes effect together") {
            f.configuration.issue == nil && f.configuration.theme == .standard && keyboard.keyBindings.mappings.isEmpty
        }
    }

    @Test
    func missingConfigurationPreservesTheLiveSnapshotUntilTheUserChoosesToRecreateIt() throws {
        let f = try ConfigurationFixture(contents: "map q x\neditor zed\nzoom page\n")
        defer { f.cleanup() }
        try FileManager.default.removeItem(at: f.file.url)
        f.configuration.reload()
        #expect(f.configuration.issue != nil)
        #expect(try f.file.read() == nil)
        #expect(f.configuration.editor == .zed)
        _ = try f.configuration.prepareForEditing()
        #expect(f.configuration.issue == nil)
        #expect(f.configuration.keyBindings.mappings["q"] == "x")
        #expect(f.configuration.editor == .zed)
        #expect(f.configuration.preferences.value(.zoom) == "page")
    }
}
