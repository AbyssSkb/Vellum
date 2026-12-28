import Foundation
import Testing
@testable import VellumCore

@Suite("Settings preferences")
@MainActor
struct SettingsPreferencesTests {
    @Test
    func fileEditsRoundTripThroughReaderPreferences() throws {
        let f = try ConfigurationFixture()
        defer { f.cleanup() }
        f.defaults.set(DoubleClickActionPreference.ai.rawValue, forKey: AppPreferenceKeys.doubleClickAction)
        let contents = "language zh\nopenmode newtab\nzoom page\nrestore true\n"
        try f.file.write(contents, replacing: nil)
        f.configuration.reload()
        #expect(AppUILanguage.saved(in: f.defaults) == .chinese)
        #expect(AppPreferences.defaultPDFOpenMode(in: f.defaults) == .newTabs)
        #expect(AppPreferences.openFileZoomBehavior(in: f.defaults) == .fitPage)
        #expect(AppPreferences.restoresPreviousTabs(in: f.defaults))
        #expect(AppPreferences.doubleClickAction(in: f.defaults) == .none)
    }

    @Test
    func invalidValuesDoNotEchoPrivateInputOrReplaceSavedPreferences() throws {
        let suite = try TestPreferences()
        defer { suite.cleanup() }
        let defaults = suite.defaults
        defaults.set(AppUILanguage.chinese.rawValue, forKey: AppPreferenceKeys.appLanguage)
        let store = SettingsPreferences(defaults: defaults)
        try store.set(.conversationLanguage, value: "Italian")
        let bad: [(SettingOption, String)] = [(.provider, "private-input"), (.explanationLanguage, ""),
                                               (.conversationModel, "bad\nprivate-input"), (.conversationEffort, "unknown")]
        for (option, value) in bad {
            let error = #expect(throws: SettingsValueError.self) { try store.set(option, value: value) }
            #expect(error?.localizedDescription.contains("private-input") == false)
            #expect(error?.localizedDescription.contains("。") == true)
        }
        #expect(defaults.object(forKey: AISettingsKeys.providerSettingsSelectionID) == nil)
        #expect(defaults.object(forKey: AISettingsKeys.apiKeyKey(for: "openai")) == nil)
        #expect(store.value(.conversationLanguage) == "Italian")
    }

    @Test
    func providerChangesPreserveLegacyOwnerAndIndependentUsageProfiles() throws {
        let suite = try TestPreferences()
        defer { suite.cleanup() }
        let defaults = suite.defaults
        defaults.set("deepseek", forKey: AISettingsKeys.providerID)
        defaults.set("legacy model", forKey: AISettingsKeys.model)
        defaults.set("https://old.example/v1", forKey: AISettingsKeys.baseURL)
        defaults.set("original", forKey: AISettingsKeys.apiKey)
        defaults.set("https://chat.example/v1", forKey: AISettingsKeys.conversationBaseURLKey(for: "anthropic"))
        let store = SettingsPreferences(defaults: defaults)
        #expect(store.value(.provider) == "deepseek")
        #expect(store.value(.explanationModel) == "legacy model")
        try store.set(.provider, value: "anthropic")
        try store.set(.conversationProvider, value: "anthropic")
        #expect(store.value(.explanationProvider) == "deepseek")
        #expect(defaults.object(forKey: AISettingsKeys.legacyKeyOwner) == nil)
        try store.set(.explanationProvider, value: "anthropic")
        #expect(defaults.string(forKey: AISettingsKeys.legacyKeyOwner) == "deepseek")
        #expect(AIConfigurationProfile.explanation.provider(in: defaults).format == .anthropicMessages)
        #expect(store.value(.explanationModel) != "legacy model")
        #expect(AIConfiguration.storedAddress(for: .preset(for: "anthropic"), defaults: defaults) == "https://chat.example/v1")
        #expect(AIConfiguration.storedAddress(for: .preset(for: "deepseek"), defaults: defaults) == "https://old.example/v1")
        try store.set(.conversationModel, value: "custom=v2")
        try store.set(.explanationModel, value: "other")
        #expect(store.value(.conversationModel) == "custom=v2")
        try store.set(.explanationProvider, value: "deepseek")
        #expect(store.value(.explanationModel) == "legacy model")
        #expect(store.value(.conversationModel) == "custom=v2")
        try store.set(.explanationProvider, value: "anthropic")
        #expect(store.value(.explanationModel) == "other")
        #expect(defaults.string(forKey: AISettingsKeys.legacyKeyOwner) == "deepseek")
        #expect(defaults.string(forKey: AISettingsKeys.apiKey) == "original")
        #expect(defaults.string(forKey: AISettingsKeys.model) == "legacy model")
        #expect(defaults.object(forKey: AISettingsKeys.baseURLKey(for: "anthropic")) == nil)
    }

    @Test
    func modelChoiceSurvivesExplicitMigrationWithoutRecreatingGlobalSettings() throws {
        let suite = try TestPreferences()
        defer { suite.cleanup() }
        let defaults = suite.defaults
        let store = SettingsPreferences(defaults: defaults)
        defaults.set("original", forKey: AISettingsKeys.model)
        try store.set(.explanationModel, value: "replacement")
        let preset = AIProviderPreset.preset(for: store.value(.explanationProvider))
        _ = try AIConfiguration.connection(for: preset, defaults: defaults, credentials: suite.credentials)
        #expect(defaults.object(forKey: AISettingsKeys.model) == nil)
        #expect(store.value(.explanationModel) == "replacement")
    }

    @Test
    func codexAllowsClearingOverridesButOnlyAdvertisedOrKnownEfforts() throws {
        let suite = try TestPreferences()
        defer { suite.cleanup() }
        let store = SettingsPreferences(defaults: suite.defaults)
        try store.set(.conversationProvider, value: "codex-cli")
        try store.set(.conversationModel, value: "chosen")
        try store.set(.conversationModel, value: "")
        #expect(store.value(.conversationModel).isEmpty)
        #expect(!store.isAvailable(.explanationEffort))
        #expect(throws: SettingsValueError.self) { try store.set(.conversationEffort, value: "future") }
        try store.set(.conversationEffort, value: "future", supportedReasoningEfforts: ["future"])
        #expect(store.value(.conversationEffort) == "future")
        #expect(store.value(.conversationModel).isEmpty)
    }

    @Test
    func dictionaryMovesRespectBoundsAndTheLatestFileList() throws {
        let fixture = try ConfigurationFixture()
        let reusable = DictionaryPopoverView.reusable
        defer { DictionaryPopoverView.reusable = reusable; fixture.cleanup() }
        let defaults = fixture.defaults
        let navigation = SettingsNavigation(configuration: fixture.configuration)
        let a = URL(fileURLWithPath: "/tmp/a.mdx"), b = URL(fileURLWithPath: "/tmp/b.mdx"), c = URL(fileURLWithPath: "/tmp/c.mdx")
        AppPreferences.setDictionaryLocations([a, b], in: defaults)
        #expect(!navigation.moveDictionary(a, by: -1))
        #expect(navigation.moveDictionary(a, by: 1))
        #expect(AppPreferences.dictionaryLocations(in: defaults) == [b, a])
        AppPreferences.setDictionaryLocations([a, b, c], in: defaults)
        #expect(navigation.moveDictionary(c, by: -1))
        #expect(AppPreferences.dictionaryLocations(in: defaults) == [a, c, b])
        AppPreferences.setDictionaryLocations([a, c], in: defaults)
        #expect(!navigation.moveDictionary(b, by: -1))
        #expect(AppPreferences.dictionaryLocations(in: defaults) == [a, c])
    }
}
