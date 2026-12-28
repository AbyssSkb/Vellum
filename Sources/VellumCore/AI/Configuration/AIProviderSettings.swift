import Foundation

enum AISettingsKeys {
    static let providerSettingsSelectionID = "AIProviderSettingsSelectionID"
    static let providerID = "AIProviderID"
    static let conversationProviderID = "AIConversationProviderID"

    static func baseURLKey(for providerID: String) -> String { "AIProvider.\(providerID).BaseURL" }
    static func apiKeyKey(for providerID: String) -> String { "AIProvider.\(providerID).APIKey" }

    // Import sources from before connections were shared and credentials bound to origins.
    static let baseURL = "AIBaseURL"
    static let model = "AIModel"
    static let apiKey = "AIApiKey"
    static let legacyKeyOwner = "AILegacyAPIKeyOwner"

    static func conversationBaseURLKey(for providerID: String) -> String { "AIConversationProvider.\(providerID).BaseURL" }
    static func conversationAPIKeyKey(for providerID: String) -> String { "AIConversationProvider.\(providerID).APIKey" }
}

enum AIConfigurationProfile: CaseIterable {
    case explanation
    case conversation

    var providerIDKey: String {
        self == .explanation ? AISettingsKeys.providerID : AISettingsKeys.conversationProviderID
    }

    private var scope: String { self == .explanation ? "AIProvider" : "AIConversationProvider" }
    func modelKey(for providerID: String) -> String { "\(scope).\(providerID).Model" }
    func reasoningEffortKey(for providerID: String) -> String { "\(scope).\(providerID).ReasoningEffort" }

    func provider(in defaults: UserDefaults) -> AIProviderPreset {
        .preset(for: defaults.string(forKey: providerIDKey) ?? AIProviderPreset.defaultID)
    }

    func selectProvider(_ preset: AIProviderPreset, in defaults: UserDefaults) {
        if self == .explanation {
            // A key may be the only global value. Don't read it just to switch providers.
            ProviderImport.pinOwner(in: defaults, unless: preset.id)
        }
        defaults.set(preset.id, forKey: providerIDKey)
    }

    func model(in defaults: UserDefaults) -> String {
        model(for: provider(in: defaults), in: defaults)
    }

    func model(for preset: AIProviderPreset, in defaults: UserDefaults) -> String {
        // An explicitly cleared model overrides both an import and the preset default.
        if let saved = defaults.string(forKey: modelKey(for: preset.id)) {
            return saved.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if self == .explanation, let model = ProviderImport(preset: preset, defaults: defaults).model { return model }
        return preset.defaultModel
    }

    var defaultCodexReasoningEffort: String { self == .explanation ? "medium" : "high" }

    func reasoningEffort(in defaults: UserDefaults) -> String? {
        reasoningEffort(for: provider(in: defaults), in: defaults)
    }

    func reasoningEffort(for preset: AIProviderPreset, in defaults: UserDefaults) -> String? {
        let saved = defaults.string(forKey: reasoningEffortKey(for: preset.id))
        return saved?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? (preset.format.usesCodexExecutable ? defaultCodexReasoningEffort : nil)
    }
}

extension AIConfiguration {
    static func storedAddress(for preset: AIProviderPreset, defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: AISettingsKeys.baseURLKey(for: preset.id))
            ?? ProviderImport(preset: preset, defaults: defaults).address ?? preset.baseURL
    }

    static func storedCodexProfile(for preset: AIProviderPreset, defaults: UserDefaults) -> String {
        precondition(preset.format.usesCodexExecutable)
        return defaults.string(forKey: AISettingsKeys.apiKeyKey(for: preset.id))
            ?? ProviderImport(preset: preset, defaults: defaults).codexProfile ?? ""
    }

    static func connection(
        for preset: AIProviderPreset, defaults: UserDefaults = .standard,
        credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared
    ) throws -> (baseURL: String, credential: String) {
        try ProviderImport(preset: preset, defaults: defaults).apply(credentials: credentials)
        let address = storedAddress(for: preset, defaults: defaults)
        if preset.format.usesCodexExecutable {
            return (address, storedCodexProfile(for: preset, defaults: defaults))
        }
        return (address, try credentials.read(credentialAccount(for: preset, address: address)) ?? "")
    }

    fileprivate static func credentialAccount(
        for preset: AIProviderPreset, address: String, importing: Bool = false
    ) throws -> String {
        if let endpoint = AIProviderEndpoint(address) { return "\(preset.id)@\(endpoint.origin)" }
        // Preserve keys from invalid legacy addresses, but never read them back for a replacement origin.
        guard importing else { throw AIExplanationError.invalidBaseURL }
        return "\(preset.id)@unbound"
    }

    static func setCredential(
        _ value: String, for preset: AIProviderPreset, address: String, defaults: UserDefaults = .standard,
        credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared
    ) throws {
        try ProviderImport(preset: preset, defaults: defaults).apply(credentials: credentials)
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
        try ProviderImport(preset: preset, defaults: defaults).apply(credentials: credentials)
        defaults.set(address, forKey: AISettingsKeys.baseURLKey(for: preset.id))
    }
}

/// Settings can preview a pending import. Only explicit connection use or edits commit it.
private struct ProviderImport {
    let preset: AIProviderPreset
    let defaults: UserDefaults

    private static let globalKeys = [AISettingsKeys.baseURL, AISettingsKeys.model, AISettingsKeys.apiKey]

    static func pinOwner(in defaults: UserDefaults, unless newID: String? = nil) {
        guard defaults.string(forKey: AISettingsKeys.legacyKeyOwner) == nil else { return }
        let original = AIConfigurationProfile.explanation.provider(in: defaults).id
        if original != newID { defaults.set(original, forKey: AISettingsKeys.legacyKeyOwner) }
    }

    private var isOwner: Bool {
        let id = defaults.string(forKey: AISettingsKeys.legacyKeyOwner)
            ?? AIConfigurationProfile.explanation.provider(in: defaults).id
        return id == preset.id
    }

    private var chatBase: String { AISettingsKeys.conversationBaseURLKey(for: preset.id) }
    private var chatKey: String { AISettingsKeys.conversationAPIKeyKey(for: preset.id) }

    private func value(_ key: String) -> String? {
        defaults.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    private func global(_ key: String) -> String? {
        guard let saved = value(key), isOwner else { return nil }
        return saved
    }

    var address: String? { global(AISettingsKeys.baseURL) ?? value(chatBase) }
    var model: String? { global(AISettingsKeys.model) }
    var codexProfile: String? {
        if isOwner, let profile = value(AISettingsKeys.apiKey) { return profile }
        return value(chatKey)
    }

    func apply(credentials: any ProviderCredentialStore) throws {
        let hasGlobal = Self.globalKeys.contains { defaults.object(forKey: $0) != nil }
        if hasGlobal { Self.pinOwner(in: defaults) }
        let ownsGlobal = hasGlobal && isOwner
        let scopedKey = AISettingsKeys.apiKeyKey(for: preset.id)
        let migrated = "AIProvider.\(preset.id).originCredentialsMigrated"
        let needsKeychainImport = !preset.format.usesCodexExecutable && !defaults.bool(forKey: migrated)
        guard ownsGlobal || needsKeychainImport || defaults.object(forKey: chatBase) != nil
                || defaults.object(forKey: chatKey) != nil
                || (!preset.format.usesCodexExecutable && defaults.object(forKey: scopedKey) != nil)
        else { return }

        if preset.format.usesCodexExecutable {
            if defaults.object(forKey: scopedKey) == nil, let codexProfile {
                defaults.set(codexProfile, forKey: scopedKey)
            }
        } else {
            let oldKey = needsKeychainImport ? try credentials.read(preset.id) : nil
            let scoped = defaults.string(forKey: scopedKey)
            if let secret = oldKey?.nilIfEmpty ?? scoped {
                let original = AIConfiguration.storedAddress(for: preset, defaults: defaults)
                try store(secret, from: original, in: credentials)
            }
            if scoped == nil {
                if ownsGlobal, let secret = value(AISettingsKeys.apiKey) {
                    try store(secret, from: value(AISettingsKeys.baseURL) ?? preset.baseURL, in: credentials)
                }
                if let secret = value(chatKey) {
                    try store(secret, from: value(chatBase) ?? preset.baseURL, in: credentials)
                }
            }
            // Insertions are idempotent. Keep every source until all Keychain writes succeed.
            if oldKey != nil { try credentials.set("", for: preset.id) }
            defaults.set(true, forKey: migrated)
            defaults.removeObject(forKey: scopedKey)
        }

        let scopedBase = AISettingsKeys.baseURLKey(for: preset.id)
        if defaults.object(forKey: scopedBase) == nil, let address { defaults.set(address, forKey: scopedBase) }
        defaults.removeObject(forKey: chatBase)
        defaults.removeObject(forKey: chatKey)
        if ownsGlobal {
            let key = AIConfigurationProfile.explanation.modelKey(for: preset.id)
            if defaults.object(forKey: key) == nil, let model { defaults.set(model, forKey: key) }
            for key in Self.globalKeys { defaults.removeObject(forKey: key) }
            defaults.removeObject(forKey: AISettingsKeys.legacyKeyOwner)
        }
    }

    private func store(_ secret: String, from address: String, in credentials: any ProviderCredentialStore) throws {
        guard !secret.isEmpty else { return }
        let account = try AIConfiguration.credentialAccount(for: preset, address: address, importing: true)
        try credentials.insertIfMissing(secret, for: account)
    }
}
