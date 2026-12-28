import Foundation

enum AIReaderRequest: Sendable {
    case explanation(AIExplanationContext)
    case conversation(AIExplanationContext, messages: [AIConversationMessage])

    func operation(streaming: Bool) -> String {
        switch self {
        case .explanation: streaming ? "streamExplanation" : "explain"
        case .conversation: streaming ? "streamConversation" : "conversation"
        }
    }
}

protocol AIExplaining: Sendable {
    func stream(
        _ input: AIReaderRequest,
        configuration: AIConfiguration,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String
}

struct AIModelCatalog: Sendable {
    let ids: [String]
    let codexSettings: CodexSettingsSnapshot?
}

protocol AIProviderClient: AIExplaining {
    func testConnection(configuration: AIConfiguration) async throws -> String
    func testFunction(configuration: AIConfiguration) async throws -> String
    func fetchModels(configuration: AIConfiguration) async throws -> AIModelCatalog
}

extension AIProviderFormat {
    var client: any AIProviderClient {
        switch self {
        case .openAICompatible, .anthropicMessages: AIHTTPClient()
        case .codexCLI: CodexAppServerAIExplanationClient()
        }
    }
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

struct AIHTTPClient: AIProviderClient {
    var session: URLSession = .shared
    var logger: AIRequestLogger = .shared

    func testConnection(configuration: AIConfiguration) async throws -> String {
        let models = try await modelIDs(configuration: configuration, operation: "testConnection")
        let language = AppUILanguage.saved()
        return models.isEmpty ? language.text(.aiEndpointNoModels) : language.text(.aiEndpointModels(models.count))
    }

    func testFunction(configuration: AIConfiguration) async throws -> String {
        let request = try AIRequestFactory.functionTestRequest(configuration: configuration)
        do {
            _ = try await completion(request, operation: "testFunction", configuration: configuration)
            return AppUILanguage.saved().text(.aiModelResponded)
        } catch AIExplanationError.emptyResponse {
            return AppUILanguage.saved().text(.aiModelEmptyResponse)
        }
    }

    func fetchModels(configuration: AIConfiguration) async throws -> AIModelCatalog {
        let ids = try await modelIDs(configuration: configuration, operation: "fetchModels")
        return AIModelCatalog(ids: ids, codexSettings: nil)
    }

    private func modelIDs(configuration: AIConfiguration, operation: String) async throws -> [String] {
        let request = AIRequestFactory.modelsRequest(configuration: configuration)
        return try await perform(request, operation: operation, configuration: configuration, decode: AIResponseParser.modelIDs)
    }

    func stream(
        _ input: AIReaderRequest,
        configuration: AIConfiguration,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let streaming = configuration.providerFormat == .openAICompatible
        let request = try AIRequestFactory.readerRequest(input, configuration: configuration, stream: streaming)
        let operation = input.operation(streaming: streaming)
        guard streaming else {
            let text = try await completion(request, operation: operation, configuration: configuration)
            await onChunk(text)
            return text
        }
        let log = logger.start(operation: operation, configuration: configuration, request: request)
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request, delegate: AIProviderRedirectPolicy.shared)
        } catch {
            log.record(error: error, streamCompleted: false)
            throw AIExplanationError.transport(AppUILanguage.saved().text(.aiConnectionFailed(error.localizedDescription)))
        }

        var fullText = ""
        var didReceiveDone = false
        var finishReason: String?
        do {
            try validate(response: response)

            streamLoop:
            for try await line in bytes.lines {
                switch AIStreamParser.event(from: line) {
                case .chunk(let delta, let reason):
                    fullText += delta
                    if let reason { finishReason = reason }
                    await onChunk(delta)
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

            log.record(
                response: response,
                responseText: trimmed,
                streamCompleted: true,
                streamDoneReceived: didReceiveDone,
                finishReason: finishReason
            )
            return trimmed
        } catch {
            log.record(
                response: response,
                error: error,
                streamCompleted: false,
                streamDoneReceived: didReceiveDone,
                finishReason: finishReason
            )
            throw error
        }
    }

    private func validate(data: Data = Data(), response: URLResponse) throws {
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            let message = AIHTTPErrorMessage.message(from: data, statusCode: httpResponse.statusCode)
            throw AIExplanationError.server(message)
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

    private func completion(_ request: URLRequest, operation: String, configuration: AIConfiguration) async throws -> String {
        try await perform(
            request, operation: operation, configuration: configuration,
            decode: { try AIResponseParser.completionText(from: $0, providerFormat: configuration.providerFormat) },
            responseText: { $0 }
        )
    }

    private func perform<Result>(
        _ request: URLRequest,
        operation: String,
        configuration: AIConfiguration,
        decode: (Data) throws -> Result,
        responseText: (Result) -> String? = { _ in nil }
    ) async throws -> Result {
        let log = logger.start(operation: operation, configuration: configuration, request: request)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: AIProviderRedirectPolicy.shared)
        } catch {
            log.record(error: error)
            throw AIExplanationError.transport(AppUILanguage.saved().text(.aiConnectionFailed(error.localizedDescription)))
        }

        do {
            try validate(data: data, response: response)
            let result = try decode(data)
            log.record(response: response, responseText: responseText(result))
            return result
        } catch {
            log.record(response: response, error: error)
            throw error
        }
    }
}
