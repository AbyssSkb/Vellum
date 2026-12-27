import SwiftUI

struct AIConversationHistorySwitcherOverlay: View {
    @EnvironmentObject private var appState: AppState
    @State private var query = ""
    @State private var history: [AIConversationHistoryItem]?

    var body: some View {
        let items = history ?? appState.aiConversationHistory
        ReaderPicker(.conversationHistory, query: $query,
                     items: items.matchingPickerQuery(query, text: \.searchableText), id: \.id,
                     accept: { appState.restoreAIConversation(id: $0.id) }) { item, selected in
            let last = item.messages.last { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            HistoryRow(title: item.selectedText, detail: last?.content ?? item.selectedText, isSelected: selected)
        }
        .onAppear { history = items }
        .onReceive(appState.aiConversationUpdates) { item in
            // A streaming reply normally changes just the most recent record.
            if let first = history?.first, first.id == item.id, first.updatedAt <= item.updatedAt {
                history?[0] = item
            } else {
                history = appState.aiConversationHistory
            }
        }
    }
}

struct AIExplanationHistorySwitcherOverlay: View {
    @EnvironmentObject private var appState: AppState
    @State private var query = ""

    var body: some View {
        ReaderPicker(.explanationHistory, query: $query,
                     items: appState.aiExplanationHistory.matchingPickerQuery(query, text: \.searchableText), id: \.id,
                     isUpdating: appState.isLoadingAnnotations, accept: appState.restoreAIExplanation) { item, selected in
            HistoryRow(title: item.selectedText, detail: item.explanation, isSelected: selected)
        }
    }
}

private struct HistoryRow: View {
    let title: String
    let detail: String
    let isSelected: Bool

    var body: some View {
        ListResultLabel(title: title.pickerLine, detail: detail.pickerLine, isSelected: isSelected)
            .padding(.horizontal, 12)
            .frame(height: 52)
    }
}
