import AppKit
import SwiftUI
import Testing
@testable import VellumCore

@Suite("Settings window and search", .serialized)
@MainActor
struct SettingsNavigationTests {
    @Test(arguments: [720, 820])
    func nativeSearchAndPageChangesKeepTheWindowAndFieldStable(width: Int) async throws {
        let f = try Fixture(width: width)
        defer { f.close() }
        try await f.ready()
        let navigation = f.navigation
        let field = try #require(navigation.searchField)
        let original = field.convert(field.bounds, to: nil)
        let frame = f.window.frame
        navigation.focusSearch()
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("zoom", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitForTestCondition("Settings did not receive the search text") {
            navigation.selectedDestination?.anchor == .option(.zoom)
        }
        editor.setMarkedText("缩", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        for selector in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:))] {
            #expect(field.delegate?.control?(field, textView: editor, doCommandBy: selector) == false)
            #expect(navigation.page == .general)
        }
        editor.unmarkText()
        editor.selectAll(nil)
        editor.insertText("缩放", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) == true)
        #expect(navigation.page == .reading)
        #expect(navigation.destination == .option(.zoom))
        #expect(navigation.query.isEmpty)
        for page in SettingsPage.allCases {
            navigation.show(page)
            await nextTestMainQueueTurn()
            f.window.contentView?.layoutSubtreeIfNeeded()
            #expect(f.window.frame == frame)
            #expect(field.convert(field.bounds, to: nil) == original)
        }
    }

    @Test(arguments: [AppUILanguage.chinese, .english])
    func searchFindsBilingualChoicesAndShortcutsWithoutExecutingActionsOrReadingSecrets(language: AppUILanguage) throws {
        let f = try ConfigurationFixture(language: language)
        defer { f.cleanup() }
        let navigation = SettingsNavigation(configuration: f.configuration)
        let privateValue = "private-sentinel-XU43"
        let url = URL(fileURLWithPath: "/\(privateValue).mdx")
        AppPreferences.setDictionaryLocations([url], in: f.defaults)
        f.defaults.set(privateValue, forKey: AISettingsKeys.apiKey)
        #expect(navigation.set(.explanationModel, value: privateValue))
        let prompts = navigation.configuration.prompts
        try prompts.save(privateValue + " {{selectedText}}", for: .conversation, replacing: prompts.source(for: .conversation))
        let target = AISettingsTarget(page: .aiProviders, preferences: navigation.preferences)
        let validation = navigation.session.validation(for: target.preset)
        for query in ["打开时缩放", "Initial Zoom", "zoom", "适合整页"] {
            navigation.updateSearch(query)
            #expect(navigation.selectedDestination?.anchor == .option(.zoom))
        }
        navigation.updateSearch("12j")
        let reading = try #require(ShortcutCatalog.groups(language: language).first { $0.id == .reading })
        let motion = try #require(reading.items.first { $0.matchesKey("12j") })
        #expect(navigation.results.first?.id.anchor == .shortcut(.reading, motion.id))
        #expect(navigation.results.first?.title == motion.action)
        navigation.updateSearch("长按 Tab")
        #expect(navigation.results.contains { $0.id.anchor == .shortcut(.view, "Hold Tab") })
        navigation.updateSearch(privateValue)
        #expect(navigation.results.isEmpty)
        navigation.openResult()
        #expect(navigation.page == .general)
        navigation.updateSearch(target.title(for: .test, language: language))
        #expect(navigation.results.contains { $0.id == SettingsDestination(page: .aiProviders, anchor: .ai(.test)) })
        navigation.openResult()
        #expect(navigation.page.category == .aiProviders)
        #expect(!validation.isBusy)
        #expect(validation.notification == nil)
        navigation.updateSearch(language.text(.clearLog))
        #expect(navigation.selectedDestination?.anchor == .logs)
        navigation.cancelSearch()
        #expect(navigation.query.isEmpty)
        #expect(navigation.page.category == .aiProviders)
    }

    @Test
    func selectionAndEditsSurviveAnInvalidExternalSaveWithoutOverwritingIt() throws {
        let f = try ConfigurationFixture(language: .chinese)
        defer { f.cleanup() }
        let navigation = SettingsNavigation(configuration: f.configuration)
        navigation.show(.reading)
        let zooms = navigation.preferences.choices(.zoom, language: .english)
        let next = try #require(zooms.first { $0.value != navigation.preferences.value(.zoom) })
        #expect(navigation.set(.zoom, value: next.value))
        #expect(navigation.preferences.value(.zoom) == next.value)
        #expect(!FileManager.default.fileExists(atPath: f.file.url.path))
        _ = try f.configuration.prepareForEditing()
        let malformed = "language en\nbad-key true\n"
        try malformed.write(to: f.file.url, atomically: true, encoding: .utf8)
        navigation.reloadConfiguration()
        #expect(navigation.language == .chinese)
        #expect(navigation.page == .reading)
        #expect(navigation.preferences.value(.zoom) == next.value)
        let other = try #require(zooms.first { $0.value != next.value })
        #expect(!navigation.set(.zoom, value: other.value))
        #expect(navigation.configuration.diagnostic == navigation.language.text(.configLineError(2, navigation.language.text(.configUnknownKey))))
        #expect(try String(contentsOf: f.file.url, encoding: .utf8) == malformed)
    }

    @Test
    func openingSettingsTakesOverTheReaderDiagnosticAndRepairClearsIt() throws {
        let f = try ConfigurationFixture(contents: "zoom invalid\n")
        defer { f.cleanup() }
        let state = AppState(sessionDefaults: f.defaults, keyboardController: KeyboardController(
            installsKeyMonitor: false, notificationCenter: NotificationCenter()), configuration: f.configuration)
        let reader = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: .titled, backing: .buffered, defer: false)
        let settings = NSWindow(contentRect: reader.frame, styleMask: .titled, backing: .buffered, defer: false)
        reader.isReleasedWhenClosed = false
        settings.isReleasedWhenClosed = false
        let navigation = SettingsNavigation(configuration: f.configuration)
        defer { navigation.windowClosing(); settings.close(); reader.close() }
        func toast(_ window: NSWindow) -> ToastView? {
            window.contentView?.superview?.subviews.compactMap { $0 as? ToastView }.first
        }
        state.readerWindow = reader
        state.showPendingNotification()
        #expect(try #require(toast(reader)).message == f.configuration.diagnostic)
        SettingsRootView(navigation: navigation) { Issue.record("Unexpected update check") }.install(in: settings)
        #expect(toast(reader) == nil)
        try f.file.write("restore broken\n", replacing: "zoom invalid\n")
        navigation.reloadConfiguration()
        #expect(f.configuration.diagnostic != nil)
        #expect(!navigation.set(.zoom, value: "page"))
        #expect(toast(reader) == nil)
        #expect(toast(settings) == nil)
        try f.file.write("zoom page\n", replacing: "restore broken\n")
        navigation.reloadConfiguration()
        #expect(f.configuration.diagnostic == nil)
        #expect(toast(settings)?.kind == .success)
        #expect(toast(reader) == nil)
        navigation.windowClosing()
        try f.file.write("zoom invalid\n", replacing: "zoom page\n")
        f.configuration.reload()
        #expect(toast(reader)?.kind == .error)
        try f.file.write("zoom width\n", replacing: "zoom invalid\n")
        f.configuration.reload()
        #expect(toast(reader) == nil)
    }

    @Test
    func modelResultsAreShownInSettingsAndInvalidatedWhenTheModelChanges() async throws {
        let f = try Fixture(width: 820)
        defer { f.close() }
        try await f.ready()
        f.navigation.show(.aiExplanation)
        f.window.contentView?.layoutSubtreeIfNeeded()
        f.navigation.focusSearch()
        let responder = f.window.firstResponder
        let target = AISettingsTarget(page: .aiExplanation, preferences: f.navigation.preferences)
        let validation = f.navigation.session.validation(for: target.preset)
        func current() -> ToastView? {
            f.window.contentView?.layoutSubtreeIfNeeded()
            return f.window.contentView?.superview?.subviews.compactMap { $0 as? ToastView }.first
        }
        validation.finish(validation.begin(), status: .failure("Model unavailable"))
        try await waitForTestCondition("The failure appears in the settings window", dispatchAppKitEvents: true) {
            current()?.message == "Model unavailable"
        }
        #expect(current()?.kind == .error)
        #expect(f.window.firstResponder === responder)
        validation.finish(validation.begin(), status: .success("Retry succeeded"))
        try await waitForTestCondition("An immediate retry replaces its own error", timeout: .seconds(1)) {
            current()?.message == "Retry succeeded"
        }
        #expect(f.navigation.set(.explanationModel, value: "different-model"))
        try await waitForTestCondition("Changing model clears the old result") { current() == nil }
        validation.finish(validation.begin(), status: .success("Model responded"))
        try await waitForTestCondition("A fresh result is shown after correcting the model") {
            current()?.message == "Model responded" && current()?.kind == .success
        }
    }

    @Test
    func leavingAnInlineFieldCommitsToItsOriginalProfileAndProvider() throws {
        let f = try ConfigurationFixture()
        defer { f.cleanup() }
        let navigation = SettingsNavigation(configuration: f.configuration)
        let preferences = navigation.preferences
        navigation.show(.aiExplanation)
        let explanation = AISettingsTarget(page: .aiExplanation, preferences: preferences)
        let originalChat = preferences.value(.conversationModel)
        navigation.edit(.explanationModel, text: "explanation-only", for: explanation)
        navigation.show(.aiConversation)
        #expect(preferences.value(.explanationModel) == "explanation-only")
        #expect(preferences.value(.conversationModel) == originalChat)
        let chat = AISettingsTarget(page: .aiConversation, preferences: preferences)
        navigation.edit(.conversationModel, text: "chat-only", for: chat)
        #expect(navigation.set(.conversationProvider, value: "anthropic"))
        #expect(preferences.value(.conversationModel) != "chat-only")
        #expect(navigation.set(.conversationProvider, value: chat.preset.id))
        #expect(preferences.value(.conversationModel) == "chat-only")
        navigation.edit(.conversationLanguage, text: "Deutsch", for: chat)
        navigation.windowClosing()
        #expect(preferences.value(.conversationLanguage) == "Deutsch")
    }

    @Test
    func invalidOrStaleEditsCannotChangeTheActiveModel() throws {
        let f = try ConfigurationFixture()
        defer { f.cleanup() }
        let navigation = SettingsNavigation(configuration: f.configuration)
        navigation.show(.aiExplanation)
        let target = AISettingsTarget(page: .aiExplanation, preferences: navigation.preferences)
        let original = navigation.preferences.value(.explanationModel)
        navigation.edit(.explanationModel, text: "  ", for: target)
        #expect(!navigation.commitInput())
        navigation.edit(.explanationModel, text: "  ", for: target)
        #expect(navigation.session.input?.text == "  ")
        #expect(navigation.session.input?.issue == navigation.language.text(.aiMissingModel))
        #expect(!navigation.commitInput())
        #expect(navigation.preferences.value(.explanationModel) == original)
        navigation.edit(.explanationModel, text: "stale", for: target)
        #expect(navigation.session.input?.issue == nil)
        try navigation.preferences.set(.explanationProvider, value: "anthropic")
        let newModel = navigation.preferences.value(.explanationModel)
        #expect(!navigation.commitInput())
        #expect(navigation.preferences.value(.explanationModel) == newModel)
    }

    @Test
    func rejectedValuesNeverGetSavedOrPreventLeavingTheEditor() throws {
        let f = try ConfigurationFixture()
        defer { f.cleanup() }
        let navigation = SettingsNavigation(configuration: f.configuration)
        navigation.show(.aiExplanation)
        let target = AISettingsTarget(page: .aiExplanation, preferences: navigation.preferences)
        let original = navigation.preferences.value(.explanationLanguage)
        navigation.edit(.explanationLanguage, text: "", for: target)
        #expect(!navigation.commitInput())
        #expect(navigation.session.input?.issue == navigation.language.text(.settingNeedsLanguage))
        navigation.show(.aiConversation)
        #expect(navigation.page == .aiConversation)
        #expect(navigation.session.input == nil)
        #expect(navigation.preferences.value(.explanationLanguage) == original)
    }

    @Test
    func editingAModelCancelsStaleChecksButNotAnInFlightModelList() throws {
        let f = try ConfigurationFixture()
        defer { f.cleanup() }
        let navigation = SettingsNavigation(configuration: f.configuration)
        let preset = AISettingsTarget(page: .aiConversation, preferences: navigation.preferences).preset
        let validation = navigation.session.validation(for: preset)
        let old = validation.begin()
        #expect(navigation.set(.conversationModel, value: "model-a"))
        validation.finish(old, status: .success("stale"))
        #expect(validation.notification == nil)
        #expect(!validation.isBusy)
        let catalog = validation.begin(fetchingModels: true)
        #expect(navigation.set(.conversationModel, value: "model-b"))
        validation.finish(catalog, status: .idle, models: ["model-b"])
        #expect(validation.availableModels == ["model-b"])
        navigation.windowClosing()
        #expect(validation.availableModels.isEmpty)
    }

    @Test(arguments: [false, true])
    func dictionaryRefreshKeepsConcurrentRemovalAndReordering(alsoAddingFile: Bool) async throws {
        let preferences = try TestPreferences()
        let reusable = DictionaryPopoverView.reusable
        defer { DictionaryPopoverView.reusable = reusable; preferences.cleanup() }
        let first = URL(fileURLWithPath: "/tmp/first.mdx")
        let second = URL(fileURLWithPath: "/tmp/second.mdx")
        let third = URL(fileURLWithPath: "/tmp/third.mdx")
        let fourth = URL(fileURLWithPath: "/tmp/fourth.mdx")
        func save(_ locations: [URL]) { AppPreferences.setDictionaryLocations(locations, in: preferences.defaults) }
        let initial = [first, second, third]
        save(initial)
        let selected = alsoAddingFile ? [first, fourth] : [first]
        await SettingsNavigation.addDictionaries(selected, to: initial, save: save) { _ in
            await nextTestMainQueueTurn()
            var latest = AppPreferences.dictionaryLocations(in: preferences.defaults)
            latest.removeAll { $0 == second }
            latest.swapAt(0, 1)
            save(latest)
        }
        let expected = alsoAddingFile ? [third, first, fourth] : [third, first]
        #expect(AppPreferences.dictionaryLocations(in: preferences.defaults) == expected)
    }

    @Test(arguments: [AppUILanguage.english, .chinese])
    func diagnosticContentControlChangesWhatTheLoggerWrites(language: AppUILanguage) throws {
        let f = try ConfigurationFixture(language: language)
        defer { f.cleanup() }
        let configURL = try f.configuration.prepareForEditing()
        let generated = try String(contentsOf: configURL, encoding: .utf8)
        #expect(generated.contains(language.text(.logAIRequestContentSubtitle)))
        let suite = f.preferences.suiteName
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite).appendingPathComponent("test.jsonl")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let logger = AIRequestLogger(logFileURL: url) {
            AppPreferences.logsAIRequestContent(in: UserDefaults(suiteName: suite)!)
        }
        let configuration = try AIConfiguration(baseURLString: "/usr/local/bin/codex", model: "local", apiKey: "profile", providerFormat: .codexCLI)
        func record(_ text: String) {
            logger.start(operation: "codex.explain", configuration: configuration, prompt: text).record(responseText: text)
        }
        record("private-before-opt-in")
        try f.file.write("logcontent true\n", replacing: generated)
        record("private-before-reload")
        f.configuration.reload()
        record("included-after-opt-in")
        try f.file.write("logcontent false\n", replacing: "logcontent true\n")
        f.configuration.reload()
        record("private-after-opt-out")
        let logged = try logger.contents()
        #expect(logged.contains("included-after-opt-in"))
        #expect(!logged.contains("private-"))
    }

    @MainActor
    private final class Fixture {
        let config: ConfigurationFixture
        let navigation: SettingsNavigation
        let window: NSWindow

        init(width: Int) throws {
            _ = NSApplication.shared
            config = try ConfigurationFixture()
            navigation = SettingsNavigation(configuration: config.configuration)
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: CGFloat(width), height: 560),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            SettingsRootView(navigation: navigation) { Issue.record("Unexpected update check") }.install(in: window)
            window.makeKeyAndOrderFront(nil)
        }

        func ready() async throws {
            try await waitForTestCondition("Settings did not attach the native search field", dispatchAppKitEvents: true) {
                self.window.contentView?.layoutSubtreeIfNeeded()
                return self.navigation.window === self.window && (self.navigation.searchField?.bounds.width ?? 0) > 0
            }
        }

        func close() {
            navigation.windowClosing()
            window.makeFirstResponder(nil)
            window.contentView = nil
            window.close()
            config.cleanup()
        }
    }
}
