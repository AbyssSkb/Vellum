import Foundation
import Testing
@testable import VellumCore

@Suite("AI request logger")
struct AIRequestLoggerTests {
    @Test
    func defaultLogDirectoryPreservesProductionAndUnbundledPaths() {
        let appSupport = URL(fileURLWithPath: "/test-support", isDirectory: true)
        let production = appSupport.appendingPathComponent("Vellum/Logs", isDirectory: true)

        #expect(AIRequestLogger.defaultLogsDirectoryURL(
            applicationSupportURL: appSupport, bundleIdentifier: "com.abyssskb.vellum"
        ) == production)
        #expect(AIRequestLogger.defaultLogsDirectoryURL(
            applicationSupportURL: appSupport, bundleIdentifier: nil
        ) == production)
    }

    @Test
    func defaultLogDirectoryIsolatesPreviewIdentities() {
        let appSupport = URL(fileURLWithPath: "/test-support", isDirectory: true)
        let first = AIRequestLogger.defaultLogsDirectoryURL(
            applicationSupportURL: appSupport, bundleIdentifier: "com.abyssskb.vellum.preview.first"
        )
        let second = AIRequestLogger.defaultLogsDirectoryURL(
            applicationSupportURL: appSupport, bundleIdentifier: "com.abyssskb.vellum.preview.second"
        )

        #expect(first == appSupport.appendingPathComponent("com.abyssskb.vellum.preview.first/Logs", isDirectory: true))
        #expect(second == appSupport.appendingPathComponent("com.abyssskb.vellum.preview.second/Logs", isDirectory: true))
        #expect(first != second)
        #expect(first != appSupport.appendingPathComponent("Vellum/Logs", isDirectory: true))
        #expect(second != appSupport.appendingPathComponent("Vellum/Logs", isDirectory: true))
    }

    @Test
    func readingLogIsBoundedAndNeverCreatesOrFollowsFiles() throws {
        let log = try TestAIRequestLog()
        defer { log.cleanup() }
        let url = log.logger.logFileURL
        let manager = FileManager.default
        #expect(try log.logger.contents().isEmpty)
        #expect(!manager.fileExists(atPath: url.path))
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let target = url.deletingLastPathComponent().appendingPathComponent("other")
        try "private".write(to: target, atomically: true, encoding: .utf8)
        try manager.createSymbolicLink(at: url, withDestinationURL: target)
        #expect(throws: CocoaError.self) { try log.logger.contents() }
        try manager.removeItem(at: url)
        var data = Data(repeating: 0x61, count: AIRequestLogger.maximumBytes + 5)
        data.append(contentsOf: "newest\n".utf8)
        try data.write(to: url)
        let contents = try log.logger.contents()
        #expect(contents.utf8.count == AIRequestLogger.maximumBytes)
        #expect(contents.hasSuffix("newest\n"))
        #expect(try Data(contentsOf: url) == data)
    }

    @Test
    func openLogReportsRejectedLaunch() throws {
        let log = try TestAIRequestLog()
        defer { log.cleanup() }
        var openedURL: URL?

        do {
            try log.logger.openLog {
                openedURL = $0
                return false
            }
            Issue.record("Opening a log rejected by the system must report an error")
        } catch {
            #expect(error.localizedDescription == AppUILanguage.saved().text(.aiLogOpenRejected))
        }

        #expect(openedURL == log.logger.logFileURL)
        let fileURL = try #require(openedURL)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test
    func contentRequiresConsentForTheEntireRequestAndIsolatedPreferences() throws {
        let log = try TestAIRequestLog()
        let other = try TestAIRequestLog()
        defer { log.cleanup(); other.cleanup() }
        let configuration = try localConfiguration()
        var built = false
        func response() -> String {
            built = true
            return "private reply"
        }

        let pending = log.logger.start(operation: "codex.explain", configuration: configuration, prompt: "private text")
        log.setContentEnabled(true)
        pending.record(responseText: response())
        other.logger.start(operation: "codex.explain", configuration: configuration, prompt: "private text")
            .record(responseText: response())
        let enabled = log.logger.start(operation: "codex.explain", configuration: configuration, prompt: "private text")
        log.setContentEnabled(false)
        enabled.record(responseText: response())

        #expect(!built)
        #expect(try log.entries().count == 2)
        #expect(try other.entries().count == 1)
        #expect(try !log.text().contains("private"))
        #expect(try !other.text().contains("private"))

        log.setContentEnabled(true)
        log.logger.start(operation: "codex.explain", configuration: configuration, prompt: "private text")
            .record(responseText: response())
        log.setContentEnabled(false)
        let entry = try #require(log.entries().last)
        #expect(entry["requestBody"] as? String == "private text")
        #expect(entry["responseBody"] as? String == "private reply")
        #expect(entry["method"] as? String == "LOCAL")
        #expect(try !log.text().contains("private-profile"))
        #expect(try !log.text().contains("private-path"))
    }

    @Test(arguments: [false, true])
    func localErrorsNeverIncludeProcessDetailsOrNestedProviderMessages(include: Bool) async throws {
        let log = try TestAIRequestLog()
        defer { log.cleanup() }
        if include { log.setContentEnabled(true) }
        let configuration = try localConfiguration()
        let client = CodexAppServerAIExplanationClient(logger: log.logger)
        do {
            _ = try await client.testConnection(configuration: configuration)
            Issue.record("Nonexistent executable succeeded")
        } catch AIExplanationError.transport(let message) {
            #expect(message.contains("private-path"))
        }
        log.logger.start(operation: "codex.explain", configuration: configuration, prompt: "private text")
            .record(error: AIExplanationError.server(#"{"error":{"message":"private provider detail"}}"#))

        let entries = try log.entries()
        #expect(entries.compactMap { $0["error"] as? String } == ["transport", "provider"])
        #expect(try !log.text().contains("private"))
    }

    @Test
    func optedInHTTPExcerptsExcludeHeadersEndpointCredentialsAndUnknownFinishReasons() throws {
        let log = try TestAIRequestLog()
        defer { log.cleanup() }
        log.setContentEnabled(true)
        let configuration = try AIConfiguration(baseURLString: "https://example.test", model: "test", apiKey: "private-key")
        var request = URLRequest(url: try #require(URL(string: "https://private-user:private-password@private-host.test/private-path?token=private-value#private-fragment")))
        request.httpMethod = "POST"
        request.setValue("Bearer private-key", forHTTPHeaderField: "Authorization")
        request.setValue("private-custom", forHTTPHeaderField: "X-Provider-Token")
        request.setValue("private-cookie", forHTTPHeaderField: "Cookie")
        request.httpBody = Data(#"{"messages":[{"content":"Prompt text"}]}"#.utf8)
        let trace = log.logger.start(operation: "streamConversation", configuration: configuration, request: request)
        trace.record(responseText: "Reply text", streamCompleted: true, finishReason: "private-finish")
        log.logger.start(operation: "explain", configuration: configuration, request: request)
            .record(responseText: "Credential echoed: private-key")

        let entries = try log.entries()
        let first = try #require(entries.first)
        #expect((first["requestBody"] as? String)?.contains("Prompt text") == true)
        #expect(first["responseBody"] as? String == "Reply text")
        #expect(first["streamCompleted"] as? Bool == true)
        #expect(entries.last?["responseBody"] as? String == "<redacted>")
        #expect(try !log.text().contains("private"))
    }

    @Test
    func credentialsEscapedInsideRequestJSONAreStillRedacted() throws {
        let log = try TestAIRequestLog()
        defer { log.cleanup() }
        log.setContentEnabled(true)
        let configuration = try AIConfiguration(baseURLString: "https://example.test", model: "test", apiKey: "private/part\"quoted")
        var request = URLRequest(url: configuration.messagesURL)
        request.httpBody = try JSONEncoder().encode(["content": "Pasted \(configuration.apiKey)"])
        log.logger.start(operation: "explain", configuration: configuration, request: request)
            .record(responseText: "Answer")
        let entry = try #require(log.entries().first)
        #expect(entry["requestBody"] as? String == "<redacted>")
        #expect(entry["responseBody"] as? String == "Answer")
    }

    @Test
    func rotationKeepsWholeBoundedJSONLinesAndClearRemovesAllContent() throws {
        let log = try TestAIRequestLog()
        defer { log.cleanup() }
        log.setContentEnabled(true)
        let url = log.logger.logFileURL
        try log.logger.openLog { $0 == url }
        let limit = AIRequestLogger.maximumBytes
        var previous = Data("{\"requestBody\":\"".utf8)
        previous.append(Data(repeating: 0x61, count: limit - previous.count - 3))
        previous.append(contentsOf: "\"}\n".utf8)
        try previous.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)

        let configuration = try localConfiguration()
        let prompt = "Prompt\n" + String(repeating: "\u{301}", count: 24_000) + "sensitive tail"
        let reply = "Reply\n" + String(repeating: "例", count: 12_000) + "sensitive tail"
        log.logger.start(operation: "codex.explain", configuration: configuration, prompt: prompt)
            .record(responseText: reply)
        log.logger.start(operation: "codex.fetchSettings", configuration: configuration).record()

        let entries = try log.entries()
        #expect(entries.compactMap { $0["operation"] as? String } == ["codex.explain", "codex.fetchSettings"])
        let first = try #require(entries.first)
        #expect((first["requestBody"] as? String)?.hasPrefix("Prompt\n") == true)
        #expect((first["responseBody"] as? String)?.hasPrefix("Reply\n") == true)
        #expect(try !log.text().contains("sensitive tail"))
        #expect(try Data(contentsOf: url).count <= limit)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)

        try log.logger.clearLog()
        #expect(try Data(contentsOf: url).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path) == [url.lastPathComponent])
    }

    @Test
    func interruptedLastWriteDoesNotCorruptTheNextEntry() throws {
        let log = try TestAIRequestLog()
        defer { log.cleanup() }
        try log.logger.openLog { _ in true }
        try Data("{\"requestBody\":\"partial".utf8).write(to: log.logger.logFileURL)
        log.logger.start(operation: "codex.fetchSettings", configuration: try localConfiguration()).record()
        let entry = try #require(log.entries().first)
        #expect(entry["operation"] as? String == "codex.fetchSettings")
    }

    private func localConfiguration() throws -> AIConfiguration {
        try AIConfiguration(
            baseURLString: "/private-path/\(UUID().uuidString)/codex", model: "private-model",
            apiKey: "private-profile", providerFormat: .codexCLI
        )
    }
}

struct TestAIRequestLog {
    let logger: AIRequestLogger
    private let preferences: TestPreferences

    init() throws {
        preferences = try TestPreferences()
        let suiteName = preferences.suiteName
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName, isDirectory: true)
        logger = AIRequestLogger(logFileURL: directory.appendingPathComponent("ai-requests.jsonl")) {
            AppPreferences.logsAIRequestContent(in: UserDefaults(suiteName: suiteName)!)
        }
    }

    func setContentEnabled(_ enabled: Bool) {
        preferences.defaults.set(enabled, forKey: AppPreferenceKeys.logAIRequestContent)
    }

    func entries() throws -> [[String: Any]] {
        let data = try Data(contentsOf: logger.logFileURL)
        #expect(data.last == 0x0A)
        return try data.split(separator: 0x0A).map { line in
            try #require(JSONSerialization.jsonObject(with: line) as? [String: Any])
        }
    }

    func text() throws -> String {
        try String(contentsOf: logger.logFileURL, encoding: .utf8)
    }

    func cleanup() {
        preferences.cleanup()
        try? FileManager.default.removeItem(at: logger.logFileURL.deletingLastPathComponent())
    }
}
