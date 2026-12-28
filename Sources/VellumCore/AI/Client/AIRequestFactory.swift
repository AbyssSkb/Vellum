import Foundation

enum AIRequestFactory {
    static let functionTestPrompt = "Reply with OK."

    static func modelsRequest(configuration: AIConfiguration) -> URLRequest {
        var request = URLRequest(url: configuration.modelsURL)
        request.httpMethod = "GET"
        applyAuthenticationHeaders(to: &request, configuration: configuration)
        request.timeoutInterval = 30
        return request
    }

    static func functionTestRequest(configuration: AIConfiguration) throws -> URLRequest {
        try completionRequest(
            configuration: configuration, timeout: 30,
            system: nil, messages: CollectionOfOne(ChatMessage(role: "user", content: functionTestPrompt)),
            temperature: 0, maxTokens: 64, anthropicMaxTokens: 64, stream: false
        )
    }

    static func readerRequest(
        _ input: AIReaderRequest,
        configuration: AIConfiguration,
        stream: Bool,
        promptConfiguration: AIPromptConfiguration? = nil
    ) throws -> URLRequest {
        switch input {
        case .explanation(let context):
            let prompt = AIPromptRenderer.render(
                context: context,
                configuration: promptConfiguration ?? AIPromptSettings.current()
            )
            return try completionRequest(
                configuration: configuration, timeout: 60, system: prompt.system,
                messages: CollectionOfOne(ChatMessage(role: "user", content: prompt.user)),
                anthropicMaxTokens: 1200, stream: stream
            )
        case .conversation(let context, let history):
            let system = AIConversationPromptRenderer.systemPrompt(
                context: context,
                configuration: promptConfiguration ?? AIPromptSettings.current(profile: .conversation)
            )
            return try completionRequest(
                configuration: configuration, timeout: 90, system: system,
                messages: history.lazy.map { ChatMessage(role: $0.role.rawValue, content: $0.content) },
                anthropicMaxTokens: 1600, stream: stream
            )
        }
    }

    private static func completionRequest(
        configuration: AIConfiguration,
        timeout: TimeInterval,
        system: String?,
        messages: some Collection<ChatMessage>,
        temperature: Double = 0.2,
        maxTokens: Int? = nil,
        anthropicMaxTokens: Int,
        stream: Bool
    ) throws -> URLRequest {
        let url: URL
        let data: Data
        switch configuration.providerFormat {
        case .openAICompatible:
            let model = configuration.model.lowercased()
            let reasoningModels = ["gpt-5", "gpt-5-mini", "gpt-5-nano", "o1", "o1-mini", "o1-preview", "o3", "o3-mini", "o4-mini"]
            let reasoning = reasoningModels.contains { model == $0 || model.hasPrefix($0 + "-20") }
            var chat = [ChatMessage]()
            chat.reserveCapacity(messages.count + 1)
            if let system { chat.append(ChatMessage(role: "system", content: system)) }
            chat.append(contentsOf: messages)
            let body = ChatCompletionRequest(
                model: configuration.model,
                messages: chat,
                temperature: reasoning ? nil : temperature,
                maxTokens: reasoning ? nil : maxTokens,
                maxCompletionTokens: reasoning ? maxTokens : nil,
                stream: stream ? true : nil,
                enableThinking: configuration.supportsSiliconFlowThinkingControls ? false : nil
            )
            url = configuration.chatCompletionsURL
            data = try JSONEncoder().encode(body)
        case .anthropicMessages:
            let body = AnthropicMessageRequest(
                model: configuration.model, system: system, messages: Array(messages), maxTokens: anthropicMaxTokens
            )
            url = configuration.messagesURL
            data = try JSONEncoder().encode(body)
        case .codexCLI:
            throw AIExplanationError.server(AppUILanguage.saved().text(.aiCodexNoHTTPRequest))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthenticationHeaders(to: &request, configuration: configuration)
        request.timeoutInterval = timeout
        request.httpBody = data
        return request
    }

    private static func applyAuthenticationHeaders(to request: inout URLRequest, configuration: AIConfiguration) {
        switch configuration.providerFormat {
        case .openAICompatible:
            request.setValue("Bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
        case .anthropicMessages:
            request.setValue(configuration.apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .codexCLI:
            break
        }
    }
}

private struct ChatCompletionRequest: Encodable {
    let model: String
    let messages: [ChatMessage]
    let temperature: Double?
    let maxTokens: Int?
    let maxCompletionTokens: Int?
    let stream: Bool?
    let enableThinking: Bool?

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case temperature
        case maxTokens = "max_tokens"
        case maxCompletionTokens = "max_completion_tokens"
        case stream
        case enableThinking = "enable_thinking"
    }
}

struct ChatMessage: Codable {
    var role: String
    var content: String
}

private struct AnthropicMessageRequest: Encodable {
    let model: String
    let system: String?
    let messages: [ChatMessage]
    let maxTokens: Int

    enum CodingKeys: String, CodingKey {
        case model
        case system
        case messages
        case maxTokens = "max_tokens"
    }
}
