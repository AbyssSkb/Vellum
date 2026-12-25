@preconcurrency import AppKit
import Foundation

private struct AIRequestLogEntry: Encodable {
    let timestamp: Date
    let operation: String
    let provider: String
    let method: String?
    let statusCode: Int?
    let durationMs: Int
    let error: String?
    let streamCompleted: Bool?
    let streamDoneReceived: Bool?
    let finishReason: String?
    var requestBody: String?
    var responseBody: String?
}

struct AIRequestLogger: Sendable {
    static let shared = AIRequestLogger(
        logFileURL: logsDirectoryURL.appendingPathComponent("ai-requests.jsonl"),
        includesContent: { AppPreferences.logsAIRequestContent() }
    )
    static let maximumBytes = 2 * 1024 * 1024
    private static let lock = NSLock()

    let logFileURL: URL
    let includesContent: @Sendable () -> Bool

    func start(operation: String, configuration: AIConfiguration, request: URLRequest? = nil, prompt: String? = nil) -> Request {
        let capture = includesContent()
        return Request(
            logger: self, operation: operation, provider: configuration.providerFormat.title,
            method: request?.httpMethod ?? "LOCAL",
            credential: capture ? configuration.apiKey : nil,
            request: capture ? request : nil, prompt: capture ? prompt : nil
        )
    }

    struct Request {
        fileprivate let logger: AIRequestLogger
        fileprivate let operation: String
        fileprivate let provider: String
        fileprivate let method: String
        fileprivate let credential: String?
        fileprivate let request: URLRequest?
        fileprivate let prompt: String?
        fileprivate let startedAt = Date()

        func record(
            response: URLResponse? = nil,
            responseText: @autoclosure () -> String? = nil,
            error: Error? = nil,
            streamCompleted: Bool? = nil,
            streamDoneReceived: Bool? = nil,
            finishReason: String? = nil
        ) {
            let now = Date()
            var entry = AIRequestLogEntry(
                timestamp: now, operation: operation, provider: provider,
                method: ["GET", "POST", "LOCAL"].contains(method) ? method : nil,
                statusCode: (response as? HTTPURLResponse)?.statusCode,
                durationMs: max(0, Int(now.timeIntervalSince(startedAt) * 1000)),
                error: error.map(Self.errorCategory), streamCompleted: streamCompleted,
                streamDoneReceived: streamDoneReceived,
                finishReason: finishReason.map { reason in
                    switch reason {
                    case "stop", "length", "content_filter", "tool_calls", "function_call": reason
                    default: "other"
                    }
                }
            )
            // Require consent at both ends of the request. Never serialize headers, URLs,
            // executable paths, raw provider envelopes, or error descriptions.
            if let credential, error == nil, logger.includesContent(), let text = responseText() {
                if let prompt {
                    entry.requestBody = Self.preview(prompt.utf8, limit: 20_000, credential: credential)
                } else if let body = request?.httpBody {
                    entry.requestBody = Self.preview(body, limit: 20_000, credential: credential, json: true)
                }
                entry.responseBody = Self.preview(text.utf8, limit: 12_000, credential: credential)
            }
            logger.append(entry)
        }

        private static func preview<Bytes: Collection>(
            _ bytes: Bytes, limit: Int, credential: String, json: Bool = false
        ) -> String where Bytes.Element == UInt8 {
            let prefix = bytes.prefix(limit)
            let text = String(decoding: prefix, as: UTF8.self)
            if !credential.isEmpty, credential.utf8.count <= limit {
                if text.contains(credential) { return "<redacted>" }
                // Request bodies use JSONEncoder, which can escape characters in pasted keys.
                if json, credential.utf8.contains(where: { $0 < 0x20 || $0 == 0x22 || $0 == 0x2F || $0 == 0x5C }),
                   let encoded = try? JSONEncoder().encode(credential),
                   text.contains(String(decoding: encoded.dropFirst().dropLast(), as: UTF8.self)) {
                    return "<redacted>"
                }
            }
            return prefix.endIndex == bytes.endIndex ? text : text + "\n... <truncated>"
        }

        private static func errorCategory(_ error: Error) -> String {
            switch error {
            case is CancellationError: return "cancelled"
            case let failure as URLError: return "network:\(failure.code.rawValue)"
            case AIExplanationError.server: return "provider"
            case AIExplanationError.transport: return "transport"
            case AIExplanationError.emptyResponse: return "emptyResponse"
            case AIExplanationError.responseTruncated: return "responseTruncated"
            case AIExplanationError.streamEndedPrematurely: return "streamEndedPrematurely"
            case is DecodingError: return "decoding"
            default: return "failed"
            }
        }
    }

    func contents() throws -> String {
        try Self.lock.withLock {
            let manager = FileManager.default
            guard manager.fileExists(atPath: logFileURL.path) else { return "" }
            let attributes = try manager.attributesOfItem(atPath: logFileURL.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileReadInvalidFileName) }
            let file = try FileHandle(forReadingFrom: logFileURL)
            defer { try? file.close() }
            let size = try file.seekToEnd()
            if size > Self.maximumBytes {
                try file.seek(toOffset: size - UInt64(Self.maximumBytes))
            } else {
                try file.seek(toOffset: 0)
            }
            let bytes = try file.read(upToCount: Self.maximumBytes) ?? Data()
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    func openLog(using opener: (URL) -> Bool = { NSWorkspace.shared.open($0) }) throws {
        try updateFile()
        guard opener(logFileURL) else { throw LogOpenError() }
    }

    func clearLog() throws {
        try updateFile(clear: true)
    }

    private static var logsDirectoryURL: URL {
        if let override = ProcessInfo.processInfo.environment["VELLUM_AI_LOG_DIR"],
           !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: override)
        }

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return defaultLogsDirectoryURL(applicationSupportURL: appSupport, bundleIdentifier: Bundle.main.bundleIdentifier)
    }

    static func defaultLogsDirectoryURL(applicationSupportURL: URL, bundleIdentifier: String?) -> URL {
        let directoryName = bundleIdentifier == "com.abyssskb.vellum" ? "Vellum" : (bundleIdentifier ?? "Vellum")
        return applicationSupportURL
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent("Logs", isDirectory: true)
    }

    private func append(_ entry: AIRequestLogEntry) {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            var line = try encoder.encode(entry)
            line.append(0x0A)
            guard line.count <= Self.maximumBytes else { return }
            try updateFile(appending: line)
        } catch {
            NSLog("Vellum AI request logging failed")
        }
    }

    // Keep one generation, so opening and clearing always cover everything retained.
    // Inspect only the trailing newline, even for oversized logs from older releases.
    private func updateFile(appending line: Data = Data(), clear: Bool = false) throws {
        try Self.lock.withLock {
            let manager = FileManager.default
            if manager.fileExists(atPath: logFileURL.path) {
                let attributes = try manager.attributesOfItem(atPath: logFileURL.path)
                guard attributes[.type] as? FileAttributeType == .typeRegular else {
                    throw CocoaError(.fileWriteInvalidFileName)
                }
                // Older versions created the log with the user's default file mode.
                if attributes[.posixPermissions] as? Int != 0o600 {
                    try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: logFileURL.path)
                }
            } else {
                try manager.createDirectory(at: logFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard manager.createFile(atPath: logFileURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            let handle = try FileHandle(forUpdating: logFileURL)
            defer { try? handle.close() }
            var end = try handle.seekToEnd()
            var reset = clear || end > UInt64(Self.maximumBytes - line.count)
            if !reset, end > 0 {
                try handle.seek(toOffset: end - 1)
                reset = try handle.read(upToCount: 1)?.first != 0x0A
            }
            if reset {
                try handle.truncate(atOffset: 0)
                try handle.seek(toOffset: 0)
                end = 0
            }
            guard !line.isEmpty else { return }
            do {
                try handle.write(contentsOf: line)
            } catch {
                try? handle.truncate(atOffset: end)
                throw error
            }
        }
    }
}

private struct LogOpenError: LocalizedError {
    var errorDescription: String? {
        AppUILanguage.saved().text(.aiLogOpenRejected)
    }
}
