@preconcurrency import AppKit
import SwiftUI

struct AIConversationHistorySwitcherOverlay: View {
    @EnvironmentObject private var appState: AppState
    @State private var items: [AIHistorySwitcherItem]?

    var body: some View {
        let rows = items ?? appState.aiConversationHistory.map(AIHistorySwitcherItem.init)
        AIHistorySwitcherOverlay(
            mode: .conversation,
            items: rows,
            onOpen: { appState.restoreAIConversation(id: $0.id) }
        )
        .onAppear { items = rows }
        .onReceive(appState.aiConversationUpdates) { item in
            // A streaming reply normally keeps the first position. Rebuild and
            // re-sort only when a different conversation moves to the front.
            if let first = items?.first, first.id == item.id, first.updatedAt <= item.updatedAt {
                items?[0] = AIHistorySwitcherItem(item)
            } else {
                items = appState.aiConversationHistory.map(AIHistorySwitcherItem.init)
            }
        }
    }
}

struct AIExplanationHistorySwitcherOverlay: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        AIHistorySwitcherOverlay(
            mode: .explanation,
            items: appState.aiExplanationHistory.map(AIHistorySwitcherItem.init),
            onOpen: { item in
                guard let historyItem = appState.aiExplanationHistory.first(where: { $0.id == item.id }) else { return }
                appState.restoreAIExplanation(historyItem)
            }
        )
    }
}

struct HighlightSwitcherOverlay: View {
    @Environment(\.appUILanguage) private var language
    @EnvironmentObject private var appState: AppState

    var body: some View {
        AIHistorySwitcherOverlay(
            mode: .highlights,
            items: appState.highlightItems.map { AIHistorySwitcherItem($0, language: language) },
            onOpen: { item in
                guard let highlight = appState.highlightItems.first(where: { $0.id == item.id }) else { return }
                appState.openHighlight(highlight)
            }
        )
    }
}

private struct AIHistorySwitcherOverlay: View {
    enum Mode {
        case conversation
        case explanation
        case highlights

        var readerList: ReaderList {
            switch self {
            case .conversation: .conversationHistory
            case .explanation: .explanationHistory
            case .highlights: .highlights
            }
        }

        var systemImage: String {
            switch self {
            case .conversation: return "bubble.left.and.bubble.right"
            case .explanation: return "sparkles"
            case .highlights: return "highlighter"
            }
        }

        func title(in language: AppUILanguage) -> String {
            switch self {
            case .conversation: return language.text(.aiConversationHistory)
            case .explanation: return language.text(.aiExplanationHistory)
            case .highlights: return language.text(.highlights)
            }
        }

        func placeholder(in language: AppUILanguage) -> String {
            switch self {
            case .conversation: return language.text(.searchAIConversations)
            case .explanation: return language.text(.searchAIExplanations)
            case .highlights: return language.text(.searchHighlights)
            }
        }

        func emptyText(in language: AppUILanguage, hasItems: Bool) -> String {
            switch self {
            case .conversation: return language.text(.noMatchingAIConversations)
            case .explanation: return language.text(.noMatchingAIExplanations)
            case .highlights: return language.text(hasItems ? .noMatchingHighlights : .noHighlightsInFile)
            }
        }
    }

    @Environment(\.appUILanguage) private var language
    @EnvironmentObject private var appState: AppState
    let mode: Mode
    let items: [AIHistorySwitcherItem]
    let onOpen: (AIHistorySwitcherItem) -> Void
    @State private var query = ""
    @State private var selectedIndex = 0

    private var matches: [AIHistorySwitcherItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return items }

        return items.filter { item in
            item.searchableText.localizedCaseInsensitiveContains(term)
        }
    }

    private func listHeight(count: Int) -> CGFloat {
        let visibleRows = max(1, min(count, 6))
        return CGFloat(visibleRows) * AIHistorySwitcherRow.metricsHeight + CGFloat(visibleRows - 1) * 2 + 12
    }

    var body: some View {
        let matches = self.matches
        return ZStack(alignment: .top) {
            Rectangle()
                .fill(VellumColors.backgroundDeepColor.opacity(0.48))
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)

            VStack(spacing: 0) {
                searchHeader(count: matches.count)

                VellumDivider(axis: .horizontal)

                historyList(matches)
            }
            .frame(maxWidth: 620)
            .background(VellumColors.panelColor)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(VellumColors.foregroundColor.opacity(0.12), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.26), radius: 18, y: 8)
            .padding(.horizontal, 28)
            .padding(.top, 76)
        }
        .onChange(of: matches.count) { _, count in
            selectedIndex = min(selectedIndex, max(0, count - 1))
        }
    }

    private func searchHeader(count: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: mode.systemImage)
                .font(.system(size: 15))
                .foregroundStyle(VellumColors.mutedColor)
                .frame(width: 20)
                .accessibilityHidden(true)

            ListSearchField(
                text: Binding(get: { query }, set: { query = $0; selectedIndex = 0 }),
                placeholder: mode.placeholder(in: language),
                font: .systemFont(ofSize: 15, weight: .regular),
                canFocus: { [weak appState, list = mode.readerList] in appState?.presentedReaderList == list },
                onMoveUp: { selectedIndex = max(0, selectedIndex - 1) },
                onMoveDown: { selectedIndex = max(0, min(matches.count - 1, selectedIndex + 1)) },
                onCommit: openSelectedMatch,
                onCancel: dismiss
            )
            .frame(height: 30)

            ListMatchCount(count: count)
                .frame(minWidth: 24, alignment: .trailing)
            ListCloseButton(action: dismiss)
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
        .background(VellumColors.backgroundColor)
    }

    private func historyList(_ matches: [AIHistorySwitcherItem]) -> some View {
        let selectedID = matches.indices.contains(selectedIndex) ? matches[selectedIndex].id : nil
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if matches.isEmpty {
                        emptyRow
                    } else {
                        ForEach(matches) { item in
                            AIHistorySwitcherRow(
                                item: item,
                                isSelected: item.id == selectedID
                            )
                            .id(item.id)
                            .onTapGesture {
                                onOpen(item)
                            }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { onOpen(item) }
                        }
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.hidden)
            .frame(height: listHeight(count: matches.count))
            .background(VellumColors.panelColor)
            .onChange(of: selectedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private var emptyRow: some View {
        Text(mode.emptyText(in: language, hasItems: !items.isEmpty))
            .font(.system(size: 13))
            .foregroundStyle(VellumColors.mutedColor)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .frame(height: AIHistorySwitcherRow.metricsHeight)
    }

    private func openSelectedMatch() {
        let matches = self.matches
        guard matches.indices.contains(selectedIndex) else { return }
        onOpen(matches[selectedIndex])
    }

    private func dismiss() {
        appState.dismissReaderList(mode.readerList)
    }
}

private struct AIHistorySwitcherItem: Identifiable, Equatable {
    let id: UUID
    let title: String
    let preview: String
    let searchableText: String
    private(set) var updatedAt = Date.distantPast

    init(_ item: AIConversationHistoryItem) {
        id = item.id
        updatedAt = item.updatedAt
        title = item.selectedText.aiHistorySwitcherTitle
        preview = item.messages.last(where: { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.content
            ?? item.selectedText
        searchableText = item.searchableText
    }

    init(_ item: AIExplanationHistoryItem) {
        id = item.id
        title = item.selectedText.aiHistorySwitcherTitle
        preview = item.explanation
        searchableText = item.searchableText
    }

    @MainActor
    init(_ item: HighlightListItem, language: AppUILanguage) {
        id = item.id
        title = item.text.isEmpty ? language.text(.highlightWithoutText) : item.text.aiHistorySwitcherTitle
        preview = item.pageNumbers.map { language.text(.outlinePage($0)) }.joined(separator: " · ")
        searchableText = item.searchableText
    }
}

private extension String {
    var aiHistorySwitcherTitle: String {
        let title = trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        guard title.count > 52 else { return title }
        return String(title.prefix(52)) + "..."
    }
}

private struct AIHistorySwitcherRow: View {
    static let metricsHeight: CGFloat = 52
    let item: AIHistorySwitcherItem
    let isSelected: Bool

    var body: some View {
        ListResultLabel(title: item.title, detail: item.preview, isSelected: isSelected)
            .padding(.horizontal, 12)
            .frame(height: Self.metricsHeight)
            .modifier(ListResultAppearance(isSelected: isSelected))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

