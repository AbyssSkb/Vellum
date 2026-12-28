import Foundation

struct CodexAppServerAIExplanationClient: AIProviderClient {
    var logger: AIRequestLogger = .shared

    func testConnection(configuration: AIConfiguration) async throws -> String {
        let models = try await fetchSettings(configuration: configuration).models
        return models.isEmpty
            ? AppUILanguage.saved().text(.codexAvailableNoModels)
            : AppUILanguage.saved().text(.codexAvailableModels(models.count))
    }

    func testFunction(configuration: AIConfiguration) async throws -> String {
        _ = try await runTurn(
            operation: "codex.testFunction",
            prompt: AIRequestFactory.functionTestPrompt,
            configuration: configuration,
            timeout: 90,
            onChunk: nil
        )
        return AppUILanguage.saved().text(.codexResponded)
    }

    func fetchModels(configuration: AIConfiguration) async throws -> AIModelCatalog {
        let settings = try await fetchSettings(configuration: configuration)
        return AIModelCatalog(ids: settings.models.map(\.id), codexSettings: settings)
    }

    private func fetchSettings(configuration: AIConfiguration) async throws -> CodexSettingsSnapshot {
        let log = logger.start(operation: "codex.fetchSettings", configuration: configuration)
        do {
            let session = try CodexAppServerSession(configuration: configuration)
            let settings = try await session.run(timeout: 45) { session in
                var models: [CodexModelInfo] = []
                try await session.request(method: "model/list", params: modelListParams()) { message in
                    guard message["id"] as? Int == 1 else { return false }
                    models += CodexAppServerMessageParser.models(from: message)
                    guard let result = message["result"] as? [String: Any],
                          let cursor = (result["nextCursor"] as? String)?.nilIfEmpty else { return true }
                    try session.send(["id": 1, "method": "model/list", "params": modelListParams(cursor: cursor)])
                    return false
                }
                return CodexSettingsSnapshot(models: models)
            }

            log.record()
            return settings
        } catch {
            log.record(error: error)
            throw error
        }
    }

    private func modelListParams(cursor: String? = nil) -> [String: Any] {
        var params: [String: Any] = ["includeHidden": false, "limit": 100]
        if let cursor { params["cursor"] = cursor }
        return params
    }

    func stream(
        _ input: AIReaderRequest,
        configuration: AIConfiguration,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let prompt = switch input {
        case .explanation(let context):
            AIPromptRenderer.render(context: context).combined
        case .conversation(let context, let messages):
            AIConversationPromptRenderer.transcriptPrompt(context: context, messages: messages)
        }
        return try await runTurn(
            operation: "codex." + input.operation(streaming: true),
            prompt: prompt,
            configuration: configuration,
            timeout: 180,
            onChunk: onChunk
        )
    }

    private func runTurn(
        operation: String,
        prompt: String,
        configuration: AIConfiguration,
        timeout: TimeInterval,
        onChunk: (@MainActor (String) -> Void)?
    ) async throws -> String {
        let log = logger.start(operation: operation, configuration: configuration, prompt: prompt)
        do {
            let session = try CodexAppServerSession(configuration: configuration)
            let text = try await session.run(timeout: timeout) { session in
                var threadID: String?
                var turnID: String?
                var streamedText = ""
                var completedText = ""

                let params = threadStartParams(configuration: configuration)
                try await session.request(method: "thread/start", params: params) { message in
                    let responseID = message["id"] as? Int
                    if responseID == 1 {
                        guard let id = CodexAppServerMessageParser.threadID(from: message) else {
                            throw AIExplanationError.transport(AppUILanguage.saved().text(.codexMissingThreadID))
                        }
                        threadID = id
                        try session.send([
                            "id": 2,
                            "method": "turn/start",
                            "params": turnStartParams(
                                threadID: id,
                                prompt: prompt,
                                configuration: configuration
                            )
                        ])
                        return false
                    }

                    if responseID == 2 {
                        turnID = CodexAppServerMessageParser.turnID(from: message)
                        return false
                    }

                    if let delta = CodexAppServerMessageParser.agentMessageDelta(from: message, threadID: threadID, turnID: turnID) {
                        streamedText += delta
                        await onChunk?(delta)
                        return false
                    }

                    if let text = CodexAppServerMessageParser.completedAgentMessage(from: message, threadID: threadID, turnID: turnID) {
                        completedText = text
                        return false
                    }

                    return try CodexAppServerMessageParser.isTurnCompleted(message, threadID: threadID, turnID: turnID)
                }

                let text = completedText.nilIfEmpty ?? streamedText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else {
                    throw AIExplanationError.emptyResponse
                }
                return text
            }

            log.record(responseText: text)
            return text
        } catch {
            log.record(error: error)
            throw error
        }
    }

    private func startParams(configuration: AIConfiguration) -> [String: Any] {
        var params: [String: Any] = [
            "cwd": FileManager.default.homeDirectoryForCurrentUser.path,
            "environments": []
        ]
        if !configuration.model.isEmpty { params["model"] = configuration.model }
        return params
    }

    private func threadStartParams(configuration: AIConfiguration) -> [String: Any] {
        var params = startParams(configuration: configuration)
        params["ephemeral"] = true
        if let reasoningEffort = configuration.reasoningEffort {
            params["config"] = ["model_reasoning_effort": reasoningEffort]
        }

        return params
    }

    private func turnStartParams(threadID: String, prompt: String, configuration: AIConfiguration) -> [String: Any] {
        var params = startParams(configuration: configuration)
        params["threadId"] = threadID
        params["input"] = [["type": "text", "text": prompt]]
        if let reasoningEffort = configuration.reasoningEffort {
            params["effort"] = reasoningEffort
        }
        return params
    }
}

final class CodexAppServerSession: @unchecked Sendable {
    private let process: Process
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let stderrTask: Task<String, Never>
    private let stopLock = NSLock()
    private var processGroup: pid_t?
    private var isStopped = false

    func run<T: Sendable>(
        timeout: TimeInterval,
        operation: @escaping @Sendable (CodexAppServerSession) async throws -> T
    ) async throws -> T {
        defer { stop() }

        return try await withTaskCancellationHandler {
            do {
                return try await withThrowingTaskGroup(of: T.self) { group in
                    defer {
                        group.cancelAll()
                        // Close the process before the group waits for its pipe-reading child.
                        stop()
                    }
                    group.addTask {
                        try Task.checkCancellation()
                        return try await operation(self)
                    }
                    group.addTask {
                        try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                        throw AIExplanationError.transport(AppUILanguage.saved().text(.codexRequestTimedOut))
                    }

                    guard let result = try await group.next() else {
                        throw AIExplanationError.transport(AppUILanguage.saved().text(.codexRequestIncomplete))
                    }
                    try Task.checkCancellation()
                    return result
                }
            } catch {
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            self.stop()
        }
    }

    init(configuration: AIConfiguration) throws {
        let executablePath = configuration.codexExecutablePath
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw AIExplanationError.transport(AppUILanguage.saved().text(.codexNotExecutable(executablePath)))
        }

        process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = Self.arguments(configuration: configuration)
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        stderrTask = Task.detached { [stderrPipe] in
            await withCheckedContinuation { continuation in
                // A silent child must not occupy a Swift cooperative worker until it exits.
                DispatchQueue.global(qos: .utility).async {
                    let data = (try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()
                    continuation.resume(returning: String(data: data, encoding: .utf8) ?? "")
                }
            }
        }

        do {
            try process.run()
            let pid = process.processIdentifier
            // Foundation launches a separate group. It can outlive a shell wrapper.
            if pid != getpgrp(), getpgid(pid) == pid || kill(-pid, 0) == 0 {
                processGroup = pid
            }
        } catch {
            try? stderrPipe.fileHandleForWriting.close()
            throw AIExplanationError.transport(AppUILanguage.saved().text(.codexStartFailed(error.localizedDescription)))
        }
    }

    func request(
        method: String,
        params: [String: Any],
        until shouldStop: ([String: Any]) async throws -> Bool
    ) async throws {
        let initializeParams: [String: Any] = [
            "clientInfo": [
                "name": "vellum",
                "title": "Vellum",
                "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
            ],
            "capabilities": ["experimentalApi": true]
        ]
        try send(["id": 0, "method": "initialize", "params": initializeParams])
        try await readMessages { message in
            if let error = CodexAppServerMessageParser.errorMessage(from: message) {
                throw AIExplanationError.server(error)
            }
            if message["id"] as? Int == 0 {
                try send(["method": "initialized", "params": [:]])
                try send(["id": 1, "method": method, "params": params])
                return false
            }
            return try await shouldStop(message)
        }
    }

    func send(_ object: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: object)

        try Task.checkCancellation()
        try stdinPipe.fileHandleForWriting.write(contentsOf: data + Data("\n".utf8))
    }

    func readMessages(until shouldStop: ([String: Any]) async throws -> Bool) async throws {
        var iterator = try stopLock.withLock {
            try Task.checkCancellation()
            guard !isStopped else {
                throw AIExplanationError.transport(AppUILanguage.saved().text(.codexConnectionClosed))
            }
            return stdoutPipe.fileHandleForReading.bytes.lines.makeAsyncIterator()
        }
        do {
            while let line = try await iterator.next() {
                try Task.checkCancellation()
                guard let message = CodexAppServerMessageParser.message(from: line) else { continue }
                if try await shouldStop(message) {
                    return
                }
            }
        } catch {
            try Task.checkCancellation()
            throw error
        }

        try Task.checkCancellation()
        let stderr = await stderrTask.value
        throw AIExplanationError.transport(
            stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                .nilIfEmpty ?? AppUILanguage.saved().text(.codexConnectionClosed)
        )
    }

    func stop() {
        stopLock.lock()
        defer { stopLock.unlock() }
        guard !isStopped else { return }
        isStopped = true

        if let processGroup {
            kill(-processGroup, SIGKILL)
        } else if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        try? stdinPipe.fileHandleForWriting.close()
        try? stdoutPipe.fileHandleForReading.close()
        try? stderrPipe.fileHandleForReading.close()
    }

    private static func arguments(configuration: AIConfiguration) -> [String] {
        var arguments: [String] = []
        if !configuration.codexProfile.isEmpty {
            arguments.append(contentsOf: ["--profile", configuration.codexProfile])
        }
        arguments.append("app-server")
        return arguments
    }
}

enum CodexAppServerMessageParser {
    static func message(from line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func errorMessage(from message: [String: Any]) -> String? {
        if let error = message["error"] as? [String: Any] {
            return error["message"] as? String
        }
        guard message["method"] as? String == "error",
              let params = message["params"] as? [String: Any],
              params["willRetry"] as? Bool != true,
              let error = params["error"] as? [String: Any] else { return nil }
        return error["message"] as? String
    }

    static func models(from message: [String: Any]) -> [CodexModelInfo] {
        guard let result = message["result"] as? [String: Any],
              let data = result["data"] as? [[String: Any]] else {
            return []
        }

        return data.compactMap { model in
            guard let id = (model["model"] as? String)?.nilIfEmpty ?? (model["id"] as? String)?.nilIfEmpty else { return nil }
            let efforts = model["supportedReasoningEfforts"] as? [[String: Any]] ?? []
            return CodexModelInfo(
                id: id,
                supportedReasoningEfforts: efforts.compactMap { ($0["reasoningEffort"] as? String)?.nilIfEmpty }
            )
        }
    }

    static func threadID(from message: [String: Any]) -> String? {
        guard let result = message["result"] as? [String: Any],
              let thread = result["thread"] as? [String: Any] else {
            return nil
        }
        return thread["id"] as? String
    }

    static func turnID(from message: [String: Any]) -> String? {
        guard let result = message["result"] as? [String: Any],
              let turn = result["turn"] as? [String: Any] else {
            return nil
        }
        return turn["id"] as? String
    }

    static func agentMessageDelta(from message: [String: Any], threadID: String?, turnID: String?) -> String? {
        guard message["method"] as? String == "item/agentMessage/delta",
              let params = message["params"] as? [String: Any],
              matches(params: params, threadID: threadID, turnID: turnID) else {
            return nil
        }
        return (params["delta"] as? String)?.nilIfEmpty
    }

    static func completedAgentMessage(from message: [String: Any], threadID: String?, turnID: String?) -> String? {
        guard message["method"] as? String == "item/completed",
              let params = message["params"] as? [String: Any],
              matches(params: params, threadID: threadID, turnID: turnID),
              let item = params["item"] as? [String: Any],
              item["type"] as? String == "agentMessage" else {
            return nil
        }
        return (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    static func isTurnCompleted(_ message: [String: Any], threadID: String?, turnID: String?) throws -> Bool {
        guard message["method"] as? String == "turn/completed",
              let params = message["params"] as? [String: Any],
              matches(params: params, threadID: threadID, turnID: nil),
              let turn = params["turn"] as? [String: Any],
              turnID == nil || turn["id"] as? String == turnID else {
            return false
        }

        switch turn["status"] as? String {
        case "completed":
            return true
        case "failed", "interrupted":
            let error = turn["error"] as? [String: Any]
            throw AIExplanationError.server(
                (error?["message"] as? String)?.nilIfEmpty ?? AppUILanguage.saved().text(.codexRequestIncomplete)
            )
        default:
            throw AIExplanationError.transport(AppUILanguage.saved().text(.codexInvalidCompletionStatus))
        }
    }

    private static func matches(params: [String: Any], threadID: String?, turnID: String?) -> Bool {
        if let threadID, params["threadId"] as? String != threadID {
            return false
        }
        if let turnID, params["turnId"] as? String != turnID {
            return false
        }
        return true
    }
}
