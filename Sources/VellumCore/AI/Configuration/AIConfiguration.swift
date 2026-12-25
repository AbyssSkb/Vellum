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
    private let serviceURL: String?
    let defaultModel: String
    let format: AIProviderFormat

    // Listing providers must not check whether a local executable is installed.
    var baseURL: String { serviceURL ?? Self.defaultCodexExecutablePath }

    static let customID = "custom"

    static let presets: [AIProviderPreset] = [
        AIProviderPreset(
            id: "openai",
            name: "OpenAI",
            summary: "Official OpenAI API.",
            serviceURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4.1-mini",
            format: .openAICompatible
        ),
        AIProviderPreset(
            id: "deepseek",
            name: "DeepSeek",
            summary: "DeepSeek API.",
            serviceURL: "https://api.deepseek.com",
            defaultModel: "deepseek-v4-flash",
            format: .openAICompatible
        ),
        AIProviderPreset(
            id: "siliconflow",
            name: "SiliconFlow",
            summary: "SiliconFlow API.",
            serviceURL: "https://api.siliconflow.cn/v1",
            defaultModel: "deepseek-ai/DeepSeek-V3",
            format: .openAICompatible
        ),
        AIProviderPreset(
            id: "anthropic",
            name: "Anthropic",
            summary: "Official Claude API.",
            serviceURL: "https://api.anthropic.com/v1",
            defaultModel: "claude-3-5-haiku-latest",
            format: .anthropicMessages
        ),
        AIProviderPreset(
            id: "codex-cli",
            name: "Codex",
            summary: "Local Codex.",
            serviceURL: nil,
            defaultModel: "",
            format: .codexCLI
        ),
        AIProviderPreset(
            id: customID,
            name: "Custom",
            summary: "Any OpenAI-compatible endpoint.",
            serviceURL: AIConfiguration.defaultBaseURL,
            defaultModel: AIConfiguration.defaultModel,
            format: .openAICompatible
        )
    ]

    static func preset(for id: String) -> AIProviderPreset {
        presets.first { $0.id == id }
            ?? presets.first { $0.id == customID }!
    }

    private static let defaultCodexExecutablePath: String = {
        let candidates = [
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "/usr/bin/codex"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
            ?? "/opt/homebrew/bin/codex"
    }()
}

struct AIConfiguration: Sendable {
    static let defaultBaseURL = "https://api.openai.com/v1"
    static let defaultModel = "gpt-4.1-mini"

    let baseURL: URL
    let model: String
    let apiKey: String
    let providerFormat: AIProviderFormat
    let reasoningEffort: String?

    static func legacyOwner(defaults: UserDefaults) -> String {
        defaults.string(forKey: AISettingsKeys.legacyKeyOwner)
            ?? AIProviderPreset.preset(for: defaults.string(forKey: AISettingsKeys.providerID) ?? "openai").id
    }

    // Match migration precedence without moving any settings or touching credentials.
    static func storedAddress(for preset: AIProviderPreset, defaults: UserDefaults = .standard) -> String {
        if let address = defaults.string(forKey: AISettingsKeys.baseURLKey(for: preset.id)) {
            return address
        }
        if legacyOwner(defaults: defaults) == preset.id,
           let address = defaults.string(forKey: AISettingsKeys.baseURL)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
            return address
        }
        return defaults.string(forKey: AISettingsKeys.conversationBaseURLKey(for: preset.id))?
            .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? preset.baseURL
    }

    static func migrateLegacyProviderSettings(
        for preset: AIProviderPreset, defaults: UserDefaults = .standard,
        credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared
    ) throws {
        let globalKeys = [AISettingsKeys.baseURL, AISettingsKeys.model, AISettingsKeys.apiKey]
        let hasGlobal = globalKeys.contains { defaults.object(forKey: $0) != nil }
        let owner = legacyOwner(defaults: defaults)
        if hasGlobal && defaults.string(forKey: AISettingsKeys.legacyKeyOwner) == nil {
            defaults.set(owner, forKey: AISettingsKeys.legacyKeyOwner)
        }
        let ownsGlobal = hasGlobal && owner == preset.id
        let scopedBase = AISettingsKeys.baseURLKey(for: preset.id)
        let scopedKey = AISettingsKeys.apiKeyKey(for: preset.id)
        let chatBase = AISettingsKeys.conversationBaseURLKey(for: preset.id)
        let chatKey = AISettingsKeys.conversationAPIKeyKey(for: preset.id)
        let migrated = "AIProvider.\(preset.id).originCredentialsMigrated"
        guard ownsGlobal || defaults.object(forKey: chatBase) != nil || defaults.object(forKey: chatKey) != nil
                || (!preset.format.usesCodexExecutable && (!defaults.bool(forKey: migrated) || defaults.object(forKey: scopedKey) != nil))
        else { return }

        func legacy(_ key: String) -> String? {
            defaults.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
        let globalURL = ownsGlobal ? legacy(AISettingsKeys.baseURL) : nil
        let chatURL = legacy(chatBase)
        let oldURL = defaults.string(forKey: scopedBase) ?? globalURL ?? chatURL ?? preset.baseURL
        let globalSecret = ownsGlobal ? legacy(AISettingsKeys.apiKey) : nil
        let chatSecret = legacy(chatKey)
        if preset.format.usesCodexExecutable {
            if defaults.object(forKey: scopedKey) == nil, let profile = globalSecret ?? chatSecret {
                defaults.set(profile, forKey: scopedKey)
            }
        } else {
            // An invalid legacy address has no trusted origin. Preserve its key in the
            // Keychain, but never attach it to a replacement address.
            func store(_ value: String, from address: String) throws {
                guard !value.isEmpty else { return }
                let origin = AIProviderEndpoint(address)?.origin ?? "unbound"
                try credentials.insertIfMissing(value, for: "\(preset.id)@\(origin)")
            }
            let oldKey = defaults.bool(forKey: migrated) ? nil : try credentials.read(preset.id)
            if let oldKey { try store(oldKey, from: oldURL) }
            if let scoped = defaults.string(forKey: scopedKey) {
                try store(scoped, from: oldURL)
            } else {
                if let globalSecret { try store(globalSecret, from: globalURL ?? preset.baseURL) }
                if let chatSecret { try store(chatSecret, from: chatURL ?? preset.baseURL) }
            }
            if oldKey != nil { try credentials.set("", for: preset.id) }
            defaults.set(true, forKey: migrated)
            defaults.removeObject(forKey: scopedKey)
        }
        if defaults.object(forKey: scopedBase) == nil, let address = globalURL ?? chatURL {
            defaults.set(address, forKey: scopedBase)
        }
        defaults.removeObject(forKey: chatBase)
        defaults.removeObject(forKey: chatKey)
        if ownsGlobal {
            let modelKey = AISettingsKeys.modelKey(for: preset.id)
            if defaults.object(forKey: modelKey) == nil, let model = legacy(AISettingsKeys.model) {
                defaults.set(model, forKey: modelKey)
            }
            for key in globalKeys { defaults.removeObject(forKey: key) }
            defaults.removeObject(forKey: AISettingsKeys.legacyKeyOwner)
        }
    }

    static func connection(
        for preset: AIProviderPreset, defaults: UserDefaults = .standard,
        credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared
    ) throws -> (baseURL: String, credential: String) {
        try migrateLegacyProviderSettings(for: preset, defaults: defaults, credentials: credentials)
        let address = defaults.string(forKey: AISettingsKeys.baseURLKey(for: preset.id)) ?? preset.baseURL
        if preset.format.usesCodexExecutable {
            return (address, defaults.string(forKey: AISettingsKeys.apiKeyKey(for: preset.id)) ?? "")
        }
        return (address, try credentials.read(credentialAccount(for: preset, address: address)) ?? "")
    }

    private static func credentialAccount(for preset: AIProviderPreset, address: String) throws -> String {
        guard let endpoint = AIProviderEndpoint(address) else { throw AIExplanationError.invalidBaseURL }
        return "\(preset.id)@\(endpoint.origin)"
    }

    static func setCredential(
        _ value: String, for preset: AIProviderPreset, address: String, defaults: UserDefaults = .standard,
        credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared
    ) throws {
        try migrateLegacyProviderSettings(for: preset, defaults: defaults, credentials: credentials)
        if preset.format.usesCodexExecutable {
            defaults.set(value, forKey: AISettingsKeys.apiKeyKey(for: preset.id))
        } else {
            try credentials.set(value, for: credentialAccount(for: preset, address: address))
        }
    }

    static func setBaseURL(
        _ address: String, for preset: AIProviderPreset, defaults: UserDefaults = .standard,
        credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared
    ) throws {
        // Bind any pre-upgrade key before replacing the only record of its endpoint.
        try migrateLegacyProviderSettings(for: preset, defaults: defaults, credentials: credentials)
        defaults.set(address, forKey: AISettingsKeys.baseURLKey(for: preset.id))
    }

    static func current(
        profile: AIConfigurationProfile = .explanation,
        requireModel: Bool = true,
        defaults: UserDefaults = .standard,
        credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared
    ) throws -> AIConfiguration {
        let providerID = defaults.string(forKey: profile.providerIDKey)
            ?? AIProviderPreset.presets.first?.id
            ?? AIProviderPreset.customID
        let provider = AIProviderPreset.preset(for: providerID)
        let (baseURLString, apiKey) = try connection(for: provider, defaults: defaults, credentials: credentials)
        let model = defaults.string(forKey: profile.modelKey(for: provider.id)) ?? provider.defaultModel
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

        guard let endpoint = AIProviderEndpoint(trimmedBaseURL) else {
            throw AIExplanationError.invalidBaseURL
        }

        guard !requireModel || !trimmedModel.isEmpty else {
            throw AIExplanationError.missingModel
        }

        guard !trimmedAPIKey.isEmpty else {
            throw AIExplanationError.missingAPIKey
        }

        self.baseURL = endpoint.url
        self.model = trimmedModel
        self.apiKey = trimmedAPIKey
        self.providerFormat = providerFormat
    }

    var chatCompletionsURL: URL {
        AIProviderEndpoint.route(.chatCompletions, from: baseURL)
    }

    var messagesURL: URL {
        AIProviderEndpoint.route(.messages, from: baseURL)
    }

    var modelsURL: URL {
        AIProviderEndpoint.route(.models, from: baseURL)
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
}
