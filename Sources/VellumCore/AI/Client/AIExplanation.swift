import Foundation


protocol AIExplaining: Sendable {
    func testConnection(configuration: AIConfiguration) async throws -> String
    func testFunction(configuration: AIConfiguration) async throws -> String
    func fetchModels(configuration: AIConfiguration) async throws -> [String]
    func explain(context: AIExplanationContext, configuration: AIConfiguration) async throws -> String
    func streamExplanation(
        context: AIExplanationContext,
        configuration: AIConfiguration,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String
    func streamConversation(
        context: AIExplanationContext,
        messages: [AIConversationMessage],
        configuration: AIConfiguration,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String
}

final class AIProviderRedirectPolicy: NSObject, URLSessionTaskDelegate {
    static let shared = AIProviderRedirectPolicy()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let original = task.originalRequest?.url.flatMap(AIProviderEndpoint.init),
              let target = request.url.flatMap(AIProviderEndpoint.init), target.origin == original.origin else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

struct OpenAICompatibleAIExplanationClient: AIExplaining {
    var session: URLSession = .shared

    func testConnection(configuration: AIConfiguration) async throws -> String {
        let request = AIRequestFactory.connectionTestRequest(configuration: configuration)
        let (data, response) = try await data(for: request, operation: "testConnection", configuration: configuration)
        try validate(data: data, response: response)

        let models = try AIResponseParser.modelIDs(from: data)
        let language = AppUILanguage.saved()
        return models.isEmpty ? language.text(.aiEndpointNoModels) : language.text(.aiEndpointModels(models.count))
    }

    func testFunction(configuration: AIConfiguration) async throws -> String {
        let request = try AIRequestFactory.functionTestRequest(configuration: configuration)
        let (data, response) = try await data(for: request, operation: "testFunction", configuration: configuration)
        try validate(data: data, response: response)

        do {
            _ = try AIResponseParser.completionText(from: data, providerFormat: configuration.providerFormat)
            return AppUILanguage.saved().text(.aiModelResponded)
        } catch AIExplanationError.emptyResponse {
            return AppUILanguage.saved().text(.aiModelEmptyResponse)
        }
    }

    func fetchModels(configuration: AIConfiguration) async throws -> [String] {
        let request = AIRequestFactory.modelsRequest(configuration: configuration)
        let (data, response) = try await data(for: request, operation: "fetchModels", configuration: configuration)
        try validate(data: data, response: response)

        return try AIResponseParser.modelIDs(from: data)
    }

    func explain(context: AIExplanationContext, configuration: AIConfiguration) async throws -> String {
        let request = try AIRequestFactory.explanationRequest(
            context: context,
            configuration: configuration
        )
        let (data, response) = try await data(for: request, operation: "explain", configuration: configuration)
        try validate(data: data, response: response)
        return try AIResponseParser.completionText(from: data, providerFormat: configuration.providerFormat)
    }

    func streamExplanation(
        context: AIExplanationContext,
        configuration: AIConfiguration,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        if configuration.providerFormat == .anthropicMessages {
            let explanation = try await explain(context: context, configuration: configuration)
            await MainActor.run {
                onChunk(explanation)
            }
            return explanation
        }

        let request = try AIRequestFactory.streamingExplanationRequest(
            context: context,
            configuration: configuration
        )
        return try await stream(
            for: request,
            operation: "streamExplanation",
            configuration: configuration,
            onChunk: onChunk
        )
    }

    func streamConversation(
        context: AIExplanationContext,
        messages: [AIConversationMessage],
        configuration: AIConfiguration,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        if configuration.providerFormat == .anthropicMessages {
            let request = try AIRequestFactory.conversationRequest(
                context: context,
                messages: messages,
                configuration: configuration
            )
            let (data, response) = try await data(for: request, operation: "conversation", configuration: configuration)
            try validate(data: data, response: response)
            let text = try AIResponseParser.completionText(from: data, providerFormat: configuration.providerFormat)
            await MainActor.run {
                onChunk(text)
            }
            return text
        }

        let request = try AIRequestFactory.streamingConversationRequest(
            context: context,
            messages: messages,
            configuration: configuration
        )
        return try await stream(
            for: request,
            operation: "streamConversation",
            configuration: configuration,
            onChunk: onChunk
        )
    }

    private func stream(
        for request: URLRequest,
        operation: String,
        configuration: AIConfiguration,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let startedAt = Date()
        let (bytes, response) = try await bytes(
            for: request,
            operation: operation,
            configuration: configuration,
            startedAt: startedAt
        )

        var fullText = ""
        var didReceiveDone = false
        var finishReason: String?
        do {
            try validate(response: response)

            streamLoop:
            for try await line in bytes.lines {
                switch AIStreamParser.event(from: line) {
                case .chunk(let delta):
                    fullText += delta
                    await MainActor.run {
                        onChunk(delta)
                    }
                case .chunkAndFinished(let delta, let reason):
                    fullText += delta
                    finishReason = reason
                    await MainActor.run {
                        onChunk(delta)
                    }
                case .finished(let reason):
                    finishReason = reason
                case .done:
                    didReceiveDone = true
                    break streamLoop
                case .error(let message):
                    throw AIExplanationError.server(message)
                case .ignored:
                    continue
                }
            }

            let trimmed = try validatedStreamText(
                fullText,
                didReceiveDone: didReceiveDone,
                finishReason: finishReason
            )

            AIRequestLogger.recordHTTP(
                operation: operation,
                configuration: configuration,
                request: request,
                response: response,
                startedAt: startedAt,
                responseText: trimmed,
                streamCompleted: true,
                streamDoneReceived: didReceiveDone,
                finishReason: finishReason
            )
            return trimmed
        } catch {
            AIRequestLogger.recordHTTP(
                operation: operation,
                configuration: configuration,
                request: request,
                response: response,
                startedAt: startedAt,
                responseText: fullText,
                error: error,
                streamCompleted: false,
                streamDoneReceived: didReceiveDone,
                finishReason: finishReason
            )
            throw error
        }
    }

    private func validate(data: Data, response: URLResponse) throws {
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            let message = AIHTTPErrorMessage.message(from: data, statusCode: httpResponse.statusCode)
            throw AIExplanationError.server(message)
        }
    }

    private func validate(response: URLResponse) throws {
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            throw AIExplanationError.server(AIHTTPErrorMessage.message(from: Data(), statusCode: httpResponse.statusCode))
        }
    }

    private func validatedStreamText(
        _ fullText: String,
        didReceiveDone: Bool,
        finishReason: String?
    ) throws -> String {
        let trimmed = fullText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AIExplanationError.emptyResponse
        }

        if finishReason == "length" {
            throw AIExplanationError.responseTruncated
        }

        if didReceiveDone || finishReason != nil {
            return trimmed
        }

        throw AIExplanationError.streamEndedPrematurely
    }

    private func data(
        for request: URLRequest,
        operation: String,
        configuration: AIConfiguration
    ) async throws -> (Data, URLResponse) {
        let startedAt = Date()
        do {
            let (data, response) = try await session.data(for: request, delegate: AIProviderRedirectPolicy.shared)
            AIRequestLogger.recordHTTP(
                operation: operation,
                configuration: configuration,
                request: request,
                response: response,
                startedAt: startedAt,
                responseData: data
            )
            return (data, response)
        } catch {
            AIRequestLogger.recordHTTP(
                operation: operation,
                configuration: configuration,
                request: request,
                response: nil,
                startedAt: startedAt,
                error: error
            )
            throw AIExplanationError.transport(AppUILanguage.saved().text(.aiConnectionFailed(error.localizedDescription)))
        }
    }

    private func bytes(
        for request: URLRequest,
        operation: String,
        configuration: AIConfiguration,
        startedAt: Date
    ) async throws -> (URLSession.AsyncBytes, URLResponse) {
        do {
            return try await session.bytes(for: request, delegate: AIProviderRedirectPolicy.shared)
        } catch {
            AIRequestLogger.recordHTTP(
                operation: operation,
                configuration: configuration,
                request: request,
                response: nil,
                startedAt: startedAt,
                error: error
            )
            throw AIExplanationError.transport(AppUILanguage.saved().text(.aiConnectionFailed(error.localizedDescription)))
        }
    }
}

enum AIExplanationClient {
    private static let httpClient: any AIExplaining = OpenAICompatibleAIExplanationClient()
    private static let codexClient: any AIExplaining = CodexAppServerAIExplanationClient()

    static func testConnection(configuration: AIConfiguration) async throws -> String {
        try await client(for: configuration).testConnection(configuration: configuration)
    }

    static func testFunction(configuration: AIConfiguration) async throws -> String {
        try await client(for: configuration).testFunction(configuration: configuration)
    }

    static func fetchModels(configuration: AIConfiguration) async throws -> [String] {
        try await client(for: configuration).fetchModels(configuration: configuration)
    }

    static func explain(context: AIExplanationContext, configuration: AIConfiguration) async throws -> String {
        try await client(for: configuration).explain(context: context, configuration: configuration)
    }

    static func streamExplanation(
        context: AIExplanationContext,
        configuration: AIConfiguration,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        try await client(for: configuration).streamExplanation(
            context: context,
            configuration: configuration,
            onChunk: onChunk
        )
    }

    static func streamConversation(
        context: AIExplanationContext,
        messages: [AIConversationMessage],
        configuration: AIConfiguration,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        try await client(for: configuration).streamConversation(
            context: context,
            messages: messages,
            configuration: configuration,
            onChunk: onChunk
        )
    }

    static func client(for configuration: AIConfiguration) -> any AIExplaining {
        switch configuration.providerFormat {
        case .openAICompatible, .anthropicMessages:
            return httpClient
        case .codexCLI:
            return codexClient
        }
    }
}
