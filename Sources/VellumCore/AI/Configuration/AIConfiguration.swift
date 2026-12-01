import Foundation

enum AISettingsKeys {
    static let providerSettingsSelectionID = "AIProviderSettingsSelectionID"
    static let providerID = "AIProviderID"
    static let providerFormat = "AIProviderFormat"
    static let baseURL = "AIBaseURL"
    static let model = "AIModel"
    static let apiKey = "AIApiKey"
    static let legacyKeyOwner = "AILegacyAPIKeyOwner"
    static let conversationProviderID = "AIConversationProviderID"
    static let conversationProviderFormat = "AIConversationProviderFormat"

    static func baseURLKey(for providerID: String) -> String {
        providerScopedKey("BaseURL", providerID: providerID)
    }

    static func modelKey(for providerID: String) -> String {
        providerScopedKey("Model", providerID: providerID)
    }

    static func reasoningEffortKey(for providerID: String) -> String {
        providerScopedKey("ReasoningEffort", providerID: providerID)
    }

    static func apiKeyKey(for providerID: String) -> String {
        providerScopedKey("APIKey", providerID: providerID)
    }

    private static func providerScopedKey(_ name: String, providerID: String) -> String {
        "AIProvider.\(providerID).\(name)"
    }

    static func conversationBaseURLKey(for providerID: String) -> String {
        conversationProviderScopedKey("BaseURL", providerID: providerID)
    }

    static func conversationModelKey(for providerID: String) -> String {
        conversationProviderScopedKey("Model", providerID: providerID)
    }

    static func conversationReasoningEffortKey(for providerID: String) -> String {
        conversationProviderScopedKey("ReasoningEffort", providerID: providerID)
    }

    static func conversationAPIKeyKey(for providerID: String) -> String {
        conversationProviderScopedKey("APIKey", providerID: providerID)
    }

    private static func conversationProviderScopedKey(_ name: String, providerID: String) -> String {
        "AIConversationProvider.\(providerID).\(name)"
    }
}

enum AIConfigurationProfile: String, CaseIterable, Identifiable {
    case explanation
    case conversation

    var id: String { rawValue }

    var defaultCodexReasoningEffort: String {
        switch self {
        case .explanation: return "medium"
        case .conversation: return "high"
        }
    }

    func codexReasoningEffort(_ savedValue: String?) -> String {
        savedValue?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? defaultCodexReasoningEffort
    }

    var providerIDKey: String {
        switch self {
        case .explanation:
            return AISettingsKeys.providerID
        case .conversation:
            return AISettingsKeys.conversationProviderID
        }
    }

    var providerFormatKey: String {
        switch self {
        case .explanation:
            return AISettingsKeys.providerFormat
        case .conversation:
            return AISettingsKeys.conversationProviderFormat
        }
    }

    func baseURLKey(for providerID: String) -> String {
        AISettingsKeys.baseURLKey(for: providerID)
    }

    func modelKey(for providerID: String) -> String {
        switch self {
        case .explanation:
            return AISettingsKeys.modelKey(for: providerID)
        case .conversation:
            return AISettingsKeys.conversationModelKey(for: providerID)
        }
    }

    func reasoningEffortKey(for providerID: String) -> String {
        switch self {
        case .explanation:
            return AISettingsKeys.reasoningEffortKey(for: providerID)
        case .conversation:
            return AISettingsKeys.conversationReasoningEffortKey(for: providerID)
        }
    }
}

enum AIProviderFormat: String, CaseIterable, Identifiable, Sendable {
    case openAICompatible
    case anthropicMessages
    case codexCLI

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openAICompatible:
            return "OpenAI-compatible"
        case .anthropicMessages:
            return "Anthropic Messages"
        case .codexCLI:
            return "Codex"
        }
    }

    var description: String {
        switch self {
        case .openAICompatible:
            return "Uses /chat/completions and /models."
        case .anthropicMessages:
            return "Uses Anthropic /messages and /models."
        case .codexCLI:
            return "Uses local Codex with model list and streaming."
        }
    }

    var usesCodexExecutable: Bool {
        self == .codexCLI
    }

}

struct AIProviderPreset: Identifiable, Equatable {
    let id: String
    let name: String
    let summary: String
    let baseURL: String
    let defaultModel: String
    let format: AIProviderFormat

    static let customID = "custom"

    static let presets: [AIProviderPreset] = [
        AIProviderPreset(
            id: "openai",
            name: "OpenAI",
            summary: "Official OpenAI API.",
            baseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4.1-mini",
            format: .openAICompatible
        ),
        AIProviderPreset(
            id: "deepseek",
            name: "DeepSeek",
            summary: "DeepSeek API.",
            baseURL: "https://api.deepseek.com",
            defaultModel: "deepseek-v4-flash",
            format: .openAICompatible
        ),
        AIProviderPreset(
            id: "siliconflow",
            name: "SiliconFlow",
            summary: "SiliconFlow API.",
            baseURL: "https://api.siliconflow.cn/v1",
            defaultModel: "deepseek-ai/DeepSeek-V3",
            format: .openAICompatible
        ),
        AIProviderPreset(
            id: "anthropic",
            name: "Anthropic",
            summary: "Official Claude API.",
            baseURL: "https://api.anthropic.com/v1",
            defaultModel: "claude-3-5-haiku-latest",
            format: .anthropicMessages
        ),
        AIProviderPreset(
            id: "codex-cli",
            name: "Codex",
            summary: "Local Codex.",
            baseURL: Self.defaultCodexExecutablePath,
            defaultModel: "",
            format: .codexCLI
        ),
        AIProviderPreset(
            id: customID,
            name: "Custom",
            summary: "Any OpenAI-compatible endpoint.",
            baseURL: AIConfiguration.defaultBaseURL,
            defaultModel: AIConfiguration.defaultModel,
            format: .openAICompatible
        )
    ]

    static func preset(for id: String) -> AIProviderPreset {
        presets.first { $0.id == id }
            ?? presets.first { $0.id == customID }!
    }

    private static var defaultCodexExecutablePath: String {
        let candidates = [
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "/usr/bin/codex"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
            ?? "/opt/homebrew/bin/codex"
    }
}

struct AIConfiguration: Sendable {
    static let defaultBaseURL = "https://api.openai.com/v1"
    static let defaultModel = "gpt-4.1-mini"

    let baseURL: URL
    let model: String
    let apiKey: String
    let providerFormat: AIProviderFormat
    let reasoningEffort: String?

    static func migrateLegacyProviderSettings(
        defaults: UserDefaults = .standard, credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared
    ) throws {
        let providerID = defaults.string(forKey: AISettingsKeys.providerID)
            ?? AIProviderPreset.presets.first?.id
            ?? AIProviderPreset.customID
        let provider = AIProviderPreset.preset(for: providerID)
        let globalKeys = [
            (AISettingsKeys.baseURL, AISettingsKeys.baseURLKey(for: provider.id)),
            (AISettingsKeys.model, AISettingsKeys.modelKey(for: provider.id))
        ]
        let conversationKeys = AIProviderPreset.presets.map {
            (AISettingsKeys.conversationBaseURLKey(for: $0.id), AISettingsKeys.baseURLKey(for: $0.id))
        }
        for (legacyKey, scopedKey) in globalKeys + conversationKeys {
            guard defaults.object(forKey: legacyKey) != nil else { continue }
            if defaults.object(forKey: scopedKey) == nil,
               let value = defaults.string(forKey: legacyKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
                defaults.set(value, forKey: scopedKey)
            }
            defaults.removeObject(forKey: legacyKey)
        }

        // Keep the global key with its original owner across failures and provider switches.
        let owner = defaults.string(forKey: AISettingsKeys.legacyKeyOwner) ?? provider.id
        if defaults.object(forKey: AISettingsKeys.apiKey) != nil {
            defaults.set(owner, forKey: AISettingsKeys.legacyKeyOwner)
        }
        for preset in AIProviderPreset.presets {
            let scoped = AISettingsKeys.apiKeyKey(for: preset.id)
            let legacy = ((owner == preset.id ? [AISettingsKeys.apiKey] : []) + [AISettingsKeys.conversationAPIKeyKey(for: preset.id)])
                .filter { defaults.object(forKey: $0) != nil }
            let scopedValue = defaults.string(forKey: scoped)
            guard !legacy.isEmpty || (!preset.format.usesCodexExecutable && scopedValue != nil) else { continue }
            let legacyValue = legacy.lazy.compactMap {
                defaults.string(forKey: $0)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            }.first
            if preset.format.usesCodexExecutable {
                if scopedValue == nil, let legacyValue { defaults.set(legacyValue, forKey: scoped) }
            } else if let value = scopedValue ?? legacyValue {
                if !value.isEmpty { try credentials.insertIfMissing(value, for: preset.id) }
                defaults.removeObject(forKey: scoped)
            }
            for key in legacy { defaults.removeObject(forKey: key) }
        }
        if defaults.object(forKey: AISettingsKeys.legacyKeyOwner) != nil {
            defaults.removeObject(forKey: AISettingsKeys.legacyKeyOwner)
        }
    }

    static func credential(
        for preset: AIProviderPreset, defaults: UserDefaults = .standard,
        credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared
    ) throws -> String {
        if preset.format.usesCodexExecutable { return defaults.string(forKey: AISettingsKeys.apiKeyKey(for: preset.id)) ?? "" }
        return try credentials.read(preset.id) ?? ""
    }

    static func current(
        profile: AIConfigurationProfile = .explanation,
        requireModel: Bool = true,
        defaults: UserDefaults = .standard,
        credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared
    ) throws -> AIConfiguration {
        try migrateLegacyProviderSettings(defaults: defaults, credentials: credentials)
        let providerID = defaults.string(forKey: profile.providerIDKey)
            ?? AIProviderPreset.presets.first?.id
            ?? AIProviderPreset.customID
        let provider = AIProviderPreset.preset(for: providerID)
        let baseURLString = defaults.string(forKey: profile.baseURLKey(for: provider.id)) ?? provider.baseURL
        let model = defaults.string(forKey: profile.modelKey(for: provider.id)) ?? provider.defaultModel
        let apiKey = try credential(for: provider, defaults: defaults, credentials: credentials)
        let savedReasoningEffort = defaults.string(forKey: profile.reasoningEffortKey(for: provider.id))
        let reasoningEffort = provider.format.usesCodexExecutable
            ? profile.codexReasoningEffort(savedReasoningEffort)
            : savedReasoningEffort

        return try AIConfiguration(
            baseURLString: baseURLString,
            model: model,
            apiKey: apiKey,
            providerFormat: provider.format,
            reasoningEffort: reasoningEffort,
            requireModel: requireModel
        )
    }

    init(
        baseURLString: String,
        model: String,
        apiKey: String,
        providerFormat: AIProviderFormat = .openAICompatible,
        reasoningEffort: String? = nil,
        requireModel: Bool = true
    ) throws {
        let trimmedBaseURL = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.reasoningEffort = reasoningEffort?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

        if providerFormat.usesCodexExecutable {
            guard !trimmedBaseURL.isEmpty else {
                throw AIExplanationError.missingCodexExecutable
            }

            self.baseURL = URL(fileURLWithPath: trimmedBaseURL)
            self.model = trimmedModel
            self.apiKey = trimmedAPIKey
            self.providerFormat = providerFormat
            return
        }

        guard let baseURL = URL(string: trimmedBaseURL),
              let scheme = baseURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = baseURL.host, !host.isEmpty else {
            throw AIExplanationError.invalidBaseURL
        }

        guard !requireModel || !trimmedModel.isEmpty else {
            throw AIExplanationError.missingModel
        }

        guard !trimmedAPIKey.isEmpty else {
            throw AIExplanationError.missingAPIKey
        }

        self.baseURL = baseURL
        self.model = trimmedModel
        self.apiKey = trimmedAPIKey
        self.providerFormat = providerFormat
    }

    var chatCompletionsURL: URL {
        endpointURL("chat/completions")
    }

    var messagesURL: URL {
        endpointURL("messages")
    }

    var modelsURL: URL {
        endpointURL("models")
    }

    var supportsSiliconFlowThinkingControls: Bool {
        baseURL.host?.lowercased().contains("siliconflow") == true
    }

    var codexExecutablePath: String {
        baseURL.path
    }

    var codexProfile: String {
        apiKey
    }

    private func endpointURL(_ endpoint: String) -> URL {
        var url = baseURL
        let components = url.pathComponents.filter { $0 != "/" }
        let endpointComponents = endpoint.split(separator: "/").map(String.init)

        if components.suffix(endpointComponents.count).elementsEqual(endpointComponents) {
            return url
        }

        if components.suffix(2).elementsEqual(["chat", "completions"]) {
            url.deleteLastPathComponent()
            url.deleteLastPathComponent()
        } else if components.last == "models" || components.last == "messages" {
            url.deleteLastPathComponent()
        }

        for component in endpointComponents {
            url.appendPathComponent(component)
        }
        return url
    }
}
