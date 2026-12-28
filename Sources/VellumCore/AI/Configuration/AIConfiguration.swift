import Foundation

enum AIProviderFormat: Sendable {
    case openAICompatible
    case anthropicMessages
    case codexCLI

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

    var usesCodexExecutable: Bool { self == .codexCLI }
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

    static let defaultID = "openai"
    static let customID = "custom"

    private static let openAI = AIProviderPreset(
        id: defaultID,
        name: "OpenAI",
        summary: "Official OpenAI API.",
        serviceURL: "https://api.openai.com/v1",
        defaultModel: "gpt-4.1-mini",
        format: .openAICompatible
    )

    static let presets: [AIProviderPreset] = [
        openAI,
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
            serviceURL: openAI.serviceURL,
            defaultModel: openAI.defaultModel,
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
    let baseURL: URL
    let model: String
    let apiKey: String
    let providerFormat: AIProviderFormat
    let reasoningEffort: String?

    static func current(
        profile: AIConfigurationProfile = .explanation,
        requireModel: Bool = true,
        defaults: UserDefaults = .standard,
        credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared
    ) throws -> AIConfiguration {
        try AIConfiguration(for: profile.provider(in: defaults), profile: profile, requireModel: requireModel,
                            defaults: defaults, credentials: credentials)
    }

    // A provider-only connection check uses its preset, not either usage profile.
    init(
        for preset: AIProviderPreset, profile: AIConfigurationProfile?, requireModel: Bool,
        defaults: UserDefaults, credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared
    ) throws {
        let (address, key) = try Self.connection(for: preset, defaults: defaults, credentials: credentials)
        try self.init(
            baseURLString: address,
            normalizedModel: profile?.model(for: preset, in: defaults) ?? preset.defaultModel,
            apiKey: key,
            providerFormat: preset.format,
            normalizedEffort: profile?.reasoningEffort(for: preset, in: defaults),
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
        try self.init(
            baseURLString: baseURLString,
            normalizedModel: model.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: apiKey,
            providerFormat: providerFormat,
            normalizedEffort: reasoningEffort?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            requireModel: requireModel
        )
    }

    private init(
        baseURLString: String, normalizedModel: String, apiKey: String,
        providerFormat: AIProviderFormat, normalizedEffort: String?, requireModel: Bool
    ) throws {
        self.model = normalizedModel
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.providerFormat = providerFormat
        self.reasoningEffort = normalizedEffort

        if providerFormat.usesCodexExecutable {
            let path = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { throw AIExplanationError.missingCodexExecutable }
            baseURL = URL(fileURLWithPath: path)
        } else {
            guard let endpoint = AIProviderEndpoint(baseURLString) else { throw AIExplanationError.invalidBaseURL }
            guard !requireModel || !normalizedModel.isEmpty else { throw AIExplanationError.missingModel }
            guard !self.apiKey.isEmpty else { throw AIExplanationError.missingAPIKey }
            baseURL = endpoint.url
        }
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
