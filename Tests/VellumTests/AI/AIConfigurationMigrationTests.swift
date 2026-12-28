import Foundation
import Testing
@testable import VellumCore

@Suite("AI provider configuration migration")
struct AIConfigurationMigrationTests {
    @Test
    func globalSettingsStayWithOriginalProviderAfterSwitching() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let defaults = preferences.defaults
        defaults.set("deepseek", forKey: AISettingsKeys.providerID)
        defaults.set("anthropic", forKey: AISettingsKeys.providerSettingsSelectionID)
        defaults.set("anthropic", forKey: AISettingsKeys.conversationProviderID)
        defaults.set("https://original.example/v1", forKey: AISettingsKeys.baseURL)
        defaults.set("original-model", forKey: AISettingsKeys.model)
        defaults.set("original-key", forKey: AISettingsKeys.apiKey)

        do {
            _ = try AIConfiguration.current(profile: .conversation, defaults: defaults, credentials: preferences.credentials)
            Issue.record("The other provider must require its own API key")
        } catch AIExplanationError.missingAPIKey {
        } catch {
            Issue.record(error)
        }
        let original = try AIConfiguration.current(defaults: defaults, credentials: preferences.credentials)
        #expect(original.baseURL.absoluteString == "https://original.example/v1")
        #expect(original.model == "original-model")
        #expect(original.apiKey == "original-key")

        defaults.set("anthropic", forKey: AISettingsKeys.providerID)
        do {
            _ = try AIConfiguration.current(defaults: defaults, credentials: preferences.credentials)
            Issue.record("Switching providers must not copy the original API key")
        } catch AIExplanationError.missingAPIKey {
        } catch {
            Issue.record(error)
        }
        #expect(defaults.object(forKey: AISettingsKeys.baseURLKey(for: "anthropic")) == nil)
        #expect(defaults.object(forKey: AIConfigurationProfile.explanation.modelKey(for: "anthropic")) == nil)
        #expect(defaults.object(forKey: AISettingsKeys.apiKeyKey(for: "anthropic")) == nil)

        defaults.set("new-key", forKey: AISettingsKeys.apiKeyKey(for: "anthropic"))
        let selected = try AIConfiguration.current(defaults: defaults, credentials: preferences.credentials)
        let preset = AIProviderPreset.preset(for: "anthropic")
        #expect(selected.baseURL.absoluteString == preset.baseURL)
        #expect(selected.model == preset.defaultModel)
        #expect(selected.apiKey == "new-key")

        defaults.set("deepseek", forKey: AISettingsKeys.providerID)
        let restored = try AIConfiguration.current(defaults: defaults, credentials: preferences.credentials)
        #expect(restored.baseURL == original.baseURL)
        #expect(restored.model == original.model)
        #expect(restored.apiKey == original.apiKey)
        #expect(defaults.object(forKey: AISettingsKeys.baseURL) == nil)
        #expect(defaults.object(forKey: AISettingsKeys.model) == nil)
        #expect(defaults.object(forKey: AISettingsKeys.apiKey) == nil)
    }

    @Test(arguments: ["", "removed-provider"])
    func originalProviderUsesTheSameDefaultResolutionAsRuntime(providerID: String) throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let defaults = preferences.defaults
        if !providerID.isEmpty {
            defaults.set(providerID, forKey: AISettingsKeys.providerID)
        }
        defaults.set("anthropic", forKey: AISettingsKeys.providerSettingsSelectionID)
        defaults.set("original-key", forKey: AISettingsKeys.apiKey)

        let configuration = try AIConfiguration.current(defaults: defaults, credentials: preferences.credentials)
        let owner = providerID.isEmpty ? "openai" : AIProviderPreset.customID
        #expect(configuration.apiKey == "original-key")
        #expect(preferences.credentials.read(owner) == nil)
        #expect(defaults.object(forKey: AISettingsKeys.apiKeyKey(for: owner)) == nil)
        #expect(defaults.object(forKey: AISettingsKeys.apiKeyKey(for: "anthropic")) == nil)
    }

    @Test(arguments: ["", "saved"])
    func scopedSettingsIncludingEmptyValuesWinAndMigrationDoesNotRepeat(value: String) throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let defaults = preferences.defaults
        defaults.set("anthropic", forKey: AISettingsKeys.providerID)
        let keys = [
            (AISettingsKeys.baseURL, AISettingsKeys.baseURLKey(for: "anthropic")),
            (AISettingsKeys.model, AIConfigurationProfile.explanation.modelKey(for: "anthropic")),
            (AISettingsKeys.apiKey, AISettingsKeys.apiKeyKey(for: "anthropic"))
        ]
        let preset = AIProviderPreset.preset(for: "anthropic")
        for (legacyKey, scopedKey) in keys {
            defaults.set("legacy", forKey: legacyKey)
            defaults.set(legacyKey == AISettingsKeys.baseURL ? preset.baseURL : value, forKey: scopedKey)
        }
        defaults.set("legacy-chat-url", forKey: AISettingsKeys.conversationBaseURLKey(for: "anthropic"))
        defaults.set("legacy-chat-key", forKey: AISettingsKeys.conversationAPIKeyKey(for: "anthropic"))

        #expect(try AIConfiguration.connection(for: preset, defaults: defaults, credentials: preferences.credentials).credential == value)
        for (legacyKey, scopedKey) in keys {
            let expected: String? = legacyKey == AISettingsKeys.apiKey ? nil : (legacyKey == AISettingsKeys.baseURL ? preset.baseURL : value)
            #expect(defaults.string(forKey: scopedKey) == expected)
            #expect(defaults.object(forKey: legacyKey) == nil)
            defaults.removeObject(forKey: scopedKey)
        }
        try AIConfiguration.setCredential("", for: preset, address: preset.baseURL, defaults: defaults, credentials: preferences.credentials)
        #expect(try AIConfiguration.connection(for: preset, defaults: defaults, credentials: preferences.credentials).credential == "")
        for (_, scopedKey) in keys {
            #expect(defaults.object(forKey: scopedKey) == nil)
        }
    }

    @Test
    func conversationCredentialsMigrateForEveryProviderAndModelsStayIndependent() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let defaults = preferences.defaults
        for preset in AIProviderPreset.presets {
            defaults.set("https://\(preset.id).example/v1", forKey: AISettingsKeys.conversationBaseURLKey(for: preset.id))
            defaults.set("\(preset.id)-key", forKey: AISettingsKeys.conversationAPIKeyKey(for: preset.id))
            defaults.set("\(preset.id)-chat", forKey: AIConfigurationProfile.conversation.modelKey(for: preset.id))
        }

        for preset in AIProviderPreset.presets {
            let connection = try AIConfiguration.connection(for: preset, defaults: defaults, credentials: preferences.credentials)
            #expect(defaults.string(forKey: AISettingsKeys.baseURLKey(for: preset.id)) == "https://\(preset.id).example/v1")
            let profile = preset.format.usesCodexExecutable
            #expect(defaults.string(forKey: AISettingsKeys.apiKeyKey(for: preset.id)) == (profile ? "\(preset.id)-key" : nil))
            #expect(connection.credential == "\(preset.id)-key")
            #expect(defaults.object(forKey: AISettingsKeys.conversationBaseURLKey(for: preset.id)) == nil)
            #expect(defaults.object(forKey: AISettingsKeys.conversationAPIKeyKey(for: preset.id)) == nil)
            #expect(defaults.string(forKey: AIConfigurationProfile.conversation.modelKey(for: preset.id)) == "\(preset.id)-chat")
            #expect(defaults.object(forKey: AIConfigurationProfile.explanation.modelKey(for: preset.id)) == nil)
        }
    }

    @Test
    func blankLegacyValuesKeepPresetDefaults() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let defaults = preferences.defaults
        defaults.set(" \n ", forKey: AISettingsKeys.baseURL)
        defaults.set(" \n ", forKey: AISettingsKeys.model)
        defaults.set(" \n ", forKey: AISettingsKeys.conversationBaseURLKey(for: "openai"))
        defaults.set(" \n ", forKey: AISettingsKeys.conversationAPIKeyKey(for: "openai"))
        defaults.set("current-key", forKey: AISettingsKeys.apiKeyKey(for: "openai"))

        let configuration = try AIConfiguration.current(defaults: defaults, credentials: preferences.credentials)
        let preset = AIProviderPreset.preset(for: "openai")
        #expect(configuration.baseURL.absoluteString == preset.baseURL)
        #expect(configuration.model == preset.defaultModel)
        #expect(configuration.apiKey == "current-key")
    }

    @Test
    func globalOwnerCredentialsHaveConsistentPrecedenceWhenConversationLoadsFirst() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let defaults = preferences.defaults
        defaults.set("anthropic", forKey: AISettingsKeys.providerID)
        defaults.set("anthropic", forKey: AISettingsKeys.conversationProviderID)
        defaults.set("https://original.example/v1", forKey: AISettingsKeys.baseURL)
        defaults.set("explanation-model", forKey: AISettingsKeys.model)
        defaults.set("original-key", forKey: AISettingsKeys.apiKey)
        defaults.set("https://chat.example/v1", forKey: AISettingsKeys.conversationBaseURLKey(for: "anthropic"))
        defaults.set("chat-key", forKey: AISettingsKeys.conversationAPIKeyKey(for: "anthropic"))
        defaults.set("chat-model", forKey: AIConfigurationProfile.conversation.modelKey(for: "anthropic"))

        let conversation = try AIConfiguration.current(profile: .conversation, defaults: defaults, credentials: preferences.credentials)
        let explanation = try AIConfiguration.current(defaults: defaults, credentials: preferences.credentials)
        #expect(conversation.baseURL == explanation.baseURL)
        #expect(conversation.baseURL.absoluteString == "https://original.example/v1")
        #expect(conversation.apiKey == "original-key")
        #expect(explanation.apiKey == "original-key")
        #expect(conversation.model == "chat-model")
        #expect(explanation.model == "explanation-model")
    }

    @Test
    func reasoningEffortIsIndependentPerProviderAndUsage() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let defaults = preferences.defaults
        defaults.set("codex-cli", forKey: AISettingsKeys.providerID)
        defaults.set("codex-cli", forKey: AISettingsKeys.conversationProviderID)
        #expect(try AIConfiguration.current(defaults: defaults).reasoningEffort == "medium")
        #expect(try AIConfiguration.current(profile: .conversation, defaults: defaults).reasoningEffort == "high")

        defaults.set(" ultra \n", forKey: AIConfigurationProfile.explanation.reasoningEffortKey(for: "codex-cli"))
        defaults.set("low", forKey: AIConfigurationProfile.conversation.reasoningEffortKey(for: "codex-cli"))
        defaults.set("high", forKey: AIConfigurationProfile.explanation.reasoningEffortKey(for: "custom"))
        #expect(try AIConfiguration.current(defaults: defaults).reasoningEffort == "ultra")
        #expect(try AIConfiguration.current(profile: .conversation, defaults: defaults).reasoningEffort == "low")

        defaults.set(" \n", forKey: AIConfigurationProfile.explanation.reasoningEffortKey(for: "codex-cli"))
        #expect(try AIConfiguration.current(defaults: defaults).reasoningEffort == "medium")
        #expect(defaults.string(forKey: AIConfigurationProfile.explanation.reasoningEffortKey(for: "custom")) == "high")
    }

    @Test(arguments: ["", " \n "])
    func blankCodexDepthUsesApplicationDefaultForEachUsage(value: String) throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let defaults = preferences.defaults
        for profile in AIConfigurationProfile.allCases {
            defaults.set("codex-cli", forKey: profile.providerIDKey)
            defaults.set(value, forKey: profile.reasoningEffortKey(for: "codex-cli"))
            let configuration = try AIConfiguration.current(profile: profile, defaults: defaults)
            #expect(configuration.reasoningEffort == profile.defaultCodexReasoningEffort)
            #expect(defaults.string(forKey: profile.reasoningEffortKey(for: "codex-cli")) == value)
        }
    }

    @Test
    func HTTPProvidersKeepUnspecifiedReasoningDepth() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let defaults = preferences.defaults
        defaults.set("key", forKey: AISettingsKeys.apiKeyKey(for: "openai"))
        for profile in AIConfigurationProfile.allCases {
            defaults.set("openai", forKey: profile.providerIDKey)
            #expect(try AIConfiguration.current(profile: profile, defaults: defaults, credentials: preferences.credentials).reasoningEffort == nil)
        }
    }

    @Test
    func unavailableKeychainPreservesSourceAndOriginalOwnerOnRetry() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let defaults = preferences.defaults, store = preferences.credentials
        defaults.set("deepseek", forKey: AISettingsKeys.providerID)
        defaults.set("legacy", forKey: AISettingsKeys.apiKey)
        let original = AIProviderPreset.preset(for: "deepseek")
        let other = AIProviderPreset.preset(for: "anthropic")
        try AIConfiguration.setCredential("working", for: other, address: other.baseURL, defaults: defaults, credentials: store)
        store.unavailable = true
        #expect(throws: CocoaError.self) {
            try AIConfiguration.setBaseURL("https://new.example", for: original, defaults: defaults, credentials: store)
        }
        #expect(defaults.string(forKey: AISettingsKeys.apiKey) == "legacy")
        #expect(defaults.object(forKey: AISettingsKeys.baseURLKey(for: original.id)) == nil)
        defaults.set(other.id, forKey: AISettingsKeys.conversationProviderID)
        #expect(try AIConfiguration.current(profile: .conversation, defaults: defaults, credentials: store).apiKey == "working")
        for profile in AIConfigurationProfile.allCases {
            defaults.set("codex-cli", forKey: profile.providerIDKey)
            #expect(try AIConfiguration.current(profile: profile, defaults: defaults, credentials: store).providerFormat == .codexCLI)
        }
        store.unavailable = false
        #expect(try AIConfiguration.connection(for: original, defaults: defaults, credentials: store).credential == "legacy")
        #expect(defaults.string(forKey: AISettingsKeys.apiKey) == nil)
    }

    @Test
    func correctingAnInvalidLegacyAddressKeepsItsCredentialUnbound() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let defaults = preferences.defaults, store = preferences.credentials
        let preset = AIProviderPreset.preset(for: "custom")
        defaults.set("https://user:password@invalid.example/v1", forKey: AISettingsKeys.baseURLKey(for: preset.id))
        store.set("old-key", for: preset.id)

        try AIConfiguration.setBaseURL("https://invalid.example/v1", for: preset, defaults: defaults, credentials: store)
        let connection = try AIConfiguration.connection(for: preset, defaults: defaults, credentials: store)
        #expect(connection.credential.isEmpty)
        #expect(store.read("custom@unbound") == "old-key")
        #expect(store.read(preset.id) == nil)
    }

    @Test(arguments: [false, true])
    func changingProviderOriginNeverTransfersKeys(previousKeychain: Bool) throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let defaults = preferences.defaults, store = preferences.credentials
        let preset = AIProviderPreset.preset(for: "custom")
        defaults.set(preset.id, forKey: AISettingsKeys.providerID)
        let original = "https://first.example/v1"
        defaults.set(original, forKey: AISettingsKeys.baseURLKey(for: preset.id))
        if previousKeychain { store.set("first-key", for: preset.id) }
        else { defaults.set("first-key", forKey: AISettingsKeys.apiKeyKey(for: preset.id)) }
        func change(_ address: String) throws {
            try AIConfiguration.setBaseURL(address, for: preset, defaults: defaults, credentials: store)
        }
        func key() throws -> String {
            try AIConfiguration.current(defaults: defaults, credentials: store).apiKey
        }
        func expectMissingKey() throws {
            do {
                _ = try key()
                Issue.record("An unconfigured origin received a credential")
            } catch AIExplanationError.missingAPIKey {}
        }

        try change("https://FIRST.example:443/new-path")
        #expect(try key() == "first-key")
        #expect(store.read(preset.id) == nil)
        for address in ["https://second.example/v1", "https://first.example:8443/v1"] {
            try change(address)
            try expectMissingKey()
        }
        let second = "https://second.example/v1"
        try change(second)
        try AIConfiguration.setCredential("second-key", for: preset, address: second, defaults: defaults, credentials: store)
        #expect(try key() == "second-key")
        try change(original)
        #expect(try key() == "first-key")
        try change("http://localhost:8080")
        try AIConfiguration.setCredential("local", for: preset, address: "http://localhost:8080", defaults: defaults, credentials: store)
        try change("https://localhost:8080")
        try expectMissingKey()
    }

    @Test
    func keychainUpdatesAndDeletesOnlyTheSelectedServiceAndProvider() throws {
        let store = KeychainProviderCredentials(service: "VellumTests.\(UUID())")
        let separate = KeychainProviderCredentials(service: "VellumTests.\(UUID())")
        defer { try? store.set("", for: "openai"); try? store.set("", for: "custom") }
        try store.set("first", for: "openai")
        try store.insertIfMissing("stale", for: "openai")
        #expect(try store.read("openai") == "first")
        #expect(try separate.read("openai") == nil)
        try store.set("second", for: "openai")
        try store.set("other", for: "custom")
        #expect(try store.read("openai") == "second")
        try store.set("", for: "openai")
        #expect(try store.read("openai") == nil)
        #expect(try store.read("custom") == "other")
    }

}
