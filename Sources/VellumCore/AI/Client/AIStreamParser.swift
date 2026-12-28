import Foundation

enum AIStreamParser {
    enum Event: Equatable {
        case chunk(String, reason: String? = nil)
        case finished(reason: String)
        case done
        case error(String)
        case ignored
    }

    static func event(from line: String) -> Event {
        guard line.hasPrefix("data:") else { return .ignored }

        let payload = line
            .dropFirst("data:".count)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard payload != "[DONE]" else { return .done }
        guard let data = payload.data(using: .utf8) else { return .ignored }

        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           (object["error"] != nil && !(object["error"] is NSNull)) || object["type"] as? String == "error" {
            return .error(AIHTTPErrorMessage.message(from: data, statusCode: nil))
        }

        guard let chunk = try? JSONDecoder().decode(ChatCompletionStreamChunk.self, from: data),
              let choice = chunk.choices.first else {
            return .ignored
        }

        if let delta = choice.delta.content, !delta.isEmpty {
            return .chunk(delta, reason: choice.finishReason)
        }

        if let reason = choice.finishReason {
            return .finished(reason: reason)
        }

        return .ignored
    }

    private struct ChatCompletionStreamChunk: Decodable {
        var choices: [Choice]

        struct Choice: Decodable {
            var delta: Delta
            var finishReason: String?

            enum CodingKeys: String, CodingKey {
                case delta
                case finishReason = "finish_reason"
            }
        }

        struct Delta: Decodable {
            var content: String?
        }
    }
}
