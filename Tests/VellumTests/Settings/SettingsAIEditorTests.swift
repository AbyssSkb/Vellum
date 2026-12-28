import Foundation
import Testing
@testable import VellumCore

@MainActor
@Suite("Settings AI editors")
struct SettingsAIEditorTests {
    @Test
    func pickerPrefersLiteralMatchesButStillFindsAbbreviationsAndLocalizedDescriptions() {
        let models = ["deepseek-v4-flash", "dsf-pro", "dsf", "not-a-match", "new/dsf"]
            .map { AISettingsCandidate(id: $0, title: $0) }
        #expect(AISettingsCandidate.matches(models, query: " DSf ").map(\.id)
                == ["dsf", "dsf-pro", "new/dsf", "deepseek-v4-flash"])
        let providers = [AISettingsCandidate(id: "siliconflow", title: "SiliconFlow", note: "硅基流动 API")]
        #expect(AISettingsCandidate.matches(providers, query: "硅流") == providers)
        #expect(AISettingsCandidate.matches(providers, query: "流硅").isEmpty)
    }

    @Test
    func catalogKeepsCustomAndAutomaticChoicesOutOfTheCopyOnlyProviderList() {
        let preset = AIProviderPreset.preset(for: "codex-cli")
        let models = ["first", "", "second", "first"]
        let provider = AISettingsCandidate.catalog(models, current: nil, preset: preset, language: .english)
        #expect(provider.map(\.id) == ["first", "second"])
        let profile = AISettingsCandidate.catalog(models, current: "custom", preset: preset, language: .english)
        #expect(profile.map(\.id) == ["custom", "", "first", "second"])
        #expect(profile.first { $0.id.isEmpty }?.title == AppUILanguage.english.text(.useCodexDefault))
    }

    @Test
    func diagnosticsHideQueryAndEmbeddedCredentialsWithoutMigratingAKey() throws {
        let test = try TestPreferences()
        defer { test.cleanup() }
        let defaults = test.defaults
        defaults.set("https://user:password@example.com/v1", forKey: AISettingsKeys.baseURL)
        defaults.set("legacy-secret", forKey: AISettingsKeys.apiKey)
        let target = AISettingsTarget(page: .aiProviders, preferences: SettingsPreferences(defaults: defaults))
        #expect(target.displayAddress(.english) == AppUILanguage.english.text(.aiInvalidBaseURL))
        defaults.set("https://example.com/v1?token=hidden#fragment", forKey: AISettingsKeys.baseURL)
        #expect(target.displayAddress(.english) == "https://example.com/v1")
        #expect(target.displayAddress(.english, route: .models) == "https://example.com/v1/models")
        #expect(defaults.string(forKey: AISettingsKeys.apiKey) == "legacy-secret")
    }

    @Test
    func codexPreviewAndRequestRespectAnExplicitlyClearedLegacyModel() throws {
        let test = try TestPreferences()
        defer { test.cleanup() }
        let defaults = test.defaults
        defaults.set("codex-cli", forKey: AISettingsKeys.providerID)
        defaults.set("old-model", forKey: AISettingsKeys.model)
        defaults.set(" work ", forKey: AISettingsKeys.apiKey)
        let store = SettingsPreferences(defaults: defaults)
        let target = AISettingsTarget(page: .aiExplanation, preferences: store)
        #expect(store.value(.explanationModel) == "old-model")
        try store.set(.explanationModel, value: "")
        #expect(store.value(.explanationModel).isEmpty)
        #expect(AIConfiguration.storedCodexProfile(for: target.preset, defaults: defaults) == "work")
        #expect(defaults.string(forKey: AISettingsKeys.apiKey) == " work ")
        #expect(defaults.object(forKey: AISettingsKeys.apiKeyKey(for: target.preset.id)) == nil)

        let configuration = try target.configuration(fetchingModels: false)
        #expect(configuration.model.isEmpty)
        #expect(configuration.codexProfile == "work")
        #expect(defaults.object(forKey: AISettingsKeys.model) == nil)
        #expect(defaults.object(forKey: AISettingsKeys.apiKey) == nil)
    }

    @Test
    func editingACredentialCannotMoveItToANewOriginOrAnotherProvider() throws {
        let test = try TestPreferences()
        defer { test.cleanup() }
        let store = SettingsPreferences(defaults: test.defaults)
        let first = "https://first.example/v1"
        let second = "https://second.example/v1"
        test.defaults.set(first, forKey: AISettingsKeys.baseURL)
        test.defaults.set("first-key", forKey: AISettingsKeys.apiKey)
        let target = AISettingsTarget(page: .aiProviders, preferences: store)
        var draft = try AISettingsCredentialDraft(target: target, credentials: test.credentials)
        #expect(draft.value == "first-key")
        #expect(draft.address == first)
        try AIConfiguration.setBaseURL(second, for: target.preset, defaults: test.defaults, credentials: test.credentials)
        try AIConfiguration.setCredential("second-key", for: target.preset, address: second,
                                          defaults: test.defaults, credentials: test.credentials)
        try store.set(.provider, value: "anthropic")
        draft.value = " replacement "
        try draft.save()
        #expect(test.credentials.read("openai@https://first.example:443") == "replacement")
        #expect(test.credentials.read("openai@https://second.example:443") == "second-key")
        #expect(test.credentials.read("anthropic@https://first.example:443") == nil)
        #expect(test.defaults.object(forKey: AISettingsKeys.apiKey) == nil)
        #expect(test.defaults.object(forKey: AISettingsKeys.apiKeyKey(for: "openai")) == nil)
        draft.value = ""
        try draft.save()
        #expect(test.credentials.read("openai@https://first.example:443") == nil)
        #expect(test.credentials.read("openai@https://second.example:443") == "second-key")
    }

    @Test
    func providerEditorAndBothUsageProfilesRemainIndependent() throws {
        let test = try TestPreferences()
        defer { test.cleanup() }
        let store = SettingsPreferences(defaults: test.defaults)
        try store.set(.provider, value: "anthropic")
        try store.set(.explanationProvider, value: "codex-cli")
        try store.set(.conversationProvider, value: "codex-cli")
        try store.set(.explanationModel, value: "compact")
        try store.set(.conversationModel, value: "large")
        test.defaults.set("/example/codex", forKey: AISettingsKeys.baseURLKey(for: "codex-cli"))
        let connection = AISettingsTarget(page: .aiProviders, preferences: store)
        #expect(connection.preset.id == "anthropic")
        #expect(connection.modelOption == nil)
        let explanation = try AISettingsTarget(page: .aiExplanation, preferences: store).configuration(fetchingModels: false)
        let chat = try AISettingsTarget(page: .aiConversation, preferences: store).configuration(fetchingModels: false)
        #expect(explanation.model == "compact")
        #expect(explanation.reasoningEffort == "medium")
        #expect(chat.model == "large")
        #expect(chat.reasoningEffort == "high")
    }

    @Test
    func knownCodexModelRestrictsEffortButUnknownModelsDoNotInheritAnotherModelsRestrictions() {
        let snapshot = CodexSettingsSnapshot(models: [
            CodexModelInfo(id: "small", supportedReasoningEfforts: ["low", "medium"]),
            CodexModelInfo(id: "large", supportedReasoningEfforts: ["medium", "future"])
        ])
        let known = AISettingsEfforts(snapshot: snapshot, model: "large", current: "low", fallback: "high", offline: [])
        #expect(known.supported == ["medium", "future"])
        #expect(known.choices.contains("low"))
        let automatic = AISettingsEfforts(snapshot: snapshot, model: "", current: "high", fallback: "high", offline: [])
        #expect(automatic.supported == nil)
        #expect(automatic.choices == ["medium", "high"])
    }

    @Test
    func closingAnEditorKeepsItsCatalogButRejectsLateRefreshAndWindowCloseClearsEveryProvider() {
        let session = AISettingsSession()
        let preset = AIProviderPreset.preset(for: "openai")
        let validation = session.validation(for: preset)
        validation.finish(validation.begin(fetchingModels: true), status: .success("ok"), models: ["available"])
        let refresh = validation.begin(fetchingModels: true)
        validation.leaveEditor()
        validation.finish(refresh, status: .success("late"), models: ["stale"])
        #expect(session.validation(for: preset).availableModels == ["available"])
        let other = session.validation(for: AIProviderPreset.preset(for: "anthropic"))
        #expect(other.availableModels.isEmpty)
        let pending = other.begin(fetchingModels: true)
        session.invalidate()
        other.finish(pending, status: .success("late"), models: ["stale"])
        #expect(validation.availableModels.isEmpty)
        #expect(other.availableModels.isEmpty)
    }

    @Test
    func previewUsesTheActivePromptAndBuiltInContextWithProfileSpecificRendering() throws {
        let test = try TestPreferences()
        defer { test.cleanup() }
        let prompt = AIPromptConfiguration(targetLanguage: "Italian", template: "{{targetLanguage}} · {{selectedText}} · {{anchoredContext}}")
        AIPromptSettings.save(prompt, profile: .conversation, defaults: test.defaults)
        let active = AIPromptSettings.current(profile: .conversation, defaults: test.defaults)
        let chat = AISettingsPromptPreview.render(active, profile: .conversation)
        let explanation = AISettingsPromptPreview.render(active, profile: .explanation)
        #expect(chat.hasPrefix("Italian · refraction · "))
        #expect(chat.contains("<selected>refraction</selected>"))
        #expect(explanation == AIPromptRenderer.systemPrompt + "\n\n" + chat)
    }
}
