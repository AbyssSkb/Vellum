import Foundation

struct AIConversationHistoryItem: Identifiable {
    let id: UUID
    var context: AIExplanationContext
    var messages: [AIConversationMessage]
    var updatedAt: Date

    var selectedText: String {
        context.selectedText
    }

    var fileName: String {
        context.fileName
    }

    var pageNumbers: [Int] {
        context.pageNumbers
    }

    var searchableText: String {
        ([context.selectedText, context.outlineTitle] + messages.map(\.content))
            .compactMap { $0 }
            .joined(separator: " ")
    }
}

// The history and popover share only the reply in flight, never a view or its model.
// Taking a history snapshot is the only time a partial reply joins the saved messages.
@MainActor
final class AIConversationReply {
    var message = AIConversationMessage(role: .assistant, content: "")
    var updatedAt = Date()
}

struct AIExplanationHistoryItem: Identifiable {
    let id: UUID
    var selectedText: String
    var explanation: String
    var fileName: String
    var documentKey: String? = nil
    var pageNumbers: [Int]
    var updatedAt: Date

    var searchableText: String {
        [selectedText, explanation]
            .joined(separator: " ")
    }
}
