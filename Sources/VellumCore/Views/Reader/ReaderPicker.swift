import SwiftUI

extension ReaderList {
    fileprivate var presentation: (prompt: AppText, empty: AppText) {
        switch self {
        case .tabs: (.searchOpenTabs, .noMatchingTabs)
        case .quickOpen: (.searchPDFFiles, .noMatchingPDFFiles)
        case .highlights: (.searchHighlights, .noMatchingHighlights)
        case .explanationHistory: (.searchAIExplanations, .noMatchingAIExplanations)
        case .conversationHistory: (.searchAIConversations, .noMatchingAIConversations)
        }
    }

    fileprivate var rowHeight: CGFloat { self == .highlights ? 36 : 46 }
}

extension Array {
    func matchingPickerQuery(_ query: String, text: (Element) -> String) -> Self {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? self : filter { text($0).localizedCaseInsensitiveContains(term) }
    }
}

extension URL {
    var pickerDirectory: String {
        (deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }
}

extension String {
    /// Bound layout work to the visible excerpt, even for a long note or streamed reply.
    var pickerLine: String {
        prefix(180).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

struct PickerStatus {
    let text: String
    var kind: ToastKind = .info
}

/// Preserve identity when a live result moves. Ordinary arrow movement stays O(1),
/// even for a Quick Open snapshot containing tens of thousands of file paths.
private struct PickerCursor<ID: Hashable>: Equatable {
    let id: ID
    let index: Int
}

struct ReaderPicker<Item, ID: Hashable, Row: View, Tools: View, Preview: View>: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.appUILanguage) private var language
    @Binding private var query: String
    @State private var cursor: PickerCursor<ID>?
    private let list: ReaderList
    private let items: [Item]
    private let id: KeyPath<Item, ID>
    private let status: PickerStatus?
    private let isUpdating: Bool
    private let onCommandDigit: ((Int) -> Bool)?
    private let accept: (Item) -> Void
    private let row: (Item, Bool) -> Row
    private let tools: () -> Tools
    private let preview: (Item, @escaping () -> Void) -> Preview

    init(_ list: ReaderList, query: Binding<String>, items: [Item], id: KeyPath<Item, ID>,
         initialID: ID? = nil, status: PickerStatus? = nil, isUpdating: Bool = false,
         onCommandDigit: ((Int) -> Bool)? = nil, accept: @escaping (Item) -> Void,
         @ViewBuilder row: @escaping (Item, Bool) -> Row,
         @ViewBuilder tools: @escaping () -> Tools = { EmptyView() },
         @ViewBuilder preview: @escaping (Item, @escaping () -> Void) -> Preview) {
        self.list = list
        _query = query
        self.items = items
        self.id = id
        _cursor = State(initialValue: initialID.map { PickerCursor(id: $0, index: 0) })
        self.status = status
        self.isUpdating = isUpdating
        self.onCommandDigit = onCommandDigit
        self.accept = accept
        self.row = row
        self.tools = tools
        self.preview = preview
    }

    init(_ list: ReaderList, query: Binding<String>, items: [Item], id: KeyPath<Item, ID>,
         status: PickerStatus? = nil, isUpdating: Bool = false, accept: @escaping (Item) -> Void,
         @ViewBuilder row: @escaping (Item, Bool) -> Row) where Preview == EmptyView, Tools == EmptyView {
        self.init(list, query: query, items: items, id: id, status: status, isUpdating: isUpdating,
                  accept: accept, row: row, tools: { EmptyView() }, preview: { _, _ in EmptyView() })
    }

    private var selection: PickerCursor<ID>? {
        guard let first = items.first else { return nil }
        if let cursor {
            if items.indices.contains(cursor.index), items[cursor.index][keyPath: id] == cursor.id { return cursor }
            if let index = items.firstIndex(where: { $0[keyPath: id] == cursor.id }) {
                return PickerCursor(id: cursor.id, index: index)
            }
        }
        return PickerCursor(id: first[keyPath: id], index: 0)
    }

    private func move(_ delta: Int) {
        guard let selection else { return }
        let index = min(max(0, selection.index + delta), items.count - 1)
        cursor = PickerCursor(id: items[index][keyPath: id], index: index)
    }

    var body: some View {
        let generation = appState.readerListGeneration
        let current = { [weak appState, list] in
            appState?.presentedReaderList == list && appState?.readerListGeneration == generation
        }
        let cancel = { if current() { appState.dismissReaderList(list) } }
        let input = query
        let commit: (Item) -> Void = { item in
            guard current(), !isUpdating, query == input else { return }
            accept(item)
        }
        let selected = selection
        GeometryReader { geometry in
            let layout = PickerLayout(list, size: geometry.size, count: items.count)
            let surface = RoundedRectangle(cornerRadius: 8)
            ZStack(alignment: .top) {
                VellumColors.backgroundDeepColor.opacity(0.36)
                    .contentShape(Rectangle()).onTapGesture(perform: cancel)
                VStack(spacing: 0) {
                    header(current: current, commit: commit, cancel: cancel)
                    VellumDivider(axis: .horizontal)
                    HStack(spacing: 0) {
                        results(selected: selected, commit: commit)
                            .frame(width: selected == nil ? nil : layout.listWidth)
                        if layout.listWidth != nil, let selected {
                            let item = items[selected.index]
                            VellumDivider(axis: .vertical)
                            preview(item) { commit(item) }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(height: layout.height)
                }
                .frame(width: layout.width)
                .background(VellumColors.backgroundColor)
                .clipShape(surface)
                .overlay {
                    surface.strokeBorder(VellumColors.borderColor).allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.2), radius: 12, y: 5)
                .padding(.top, layout.top)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
        .onChange(of: selected, initial: true) { _, result in
            if !isUpdating { cursor = result }
        }
    }

    private func header(current: @escaping () -> Bool, commit: @escaping (Item) -> Void,
                        cancel: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13)).foregroundStyle(VellumColors.mutedColor)
                .frame(width: 16).accessibilityHidden(true)
            ListSearchField(
                text: Binding(get: { query }, set: { value in
                    guard current(), value != query else { return }
                    cursor = nil
                    query = value
                }),
                placeholder: language.text(list.presentation.prompt),
                font: .systemFont(ofSize: 14),
                canFocus: current,
                onMoveUp: { move(-1) }, onMoveDown: { move(1) },
                onCommit: { if let selection { commit(items[selection.index]) } }, onCancel: cancel,
                onCreate: { [onCommandDigit] field in
                    field.usesPickerNavigation = true
                    field.onCommandDigit = onCommandDigit
                }
            )
            .frame(height: 30)
            ListMatchCount(count: items.count)
                .frame(minWidth: 32, alignment: .trailing)
            HStack(spacing: 1) {
                tools()
                ListCloseButton(action: cancel)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(height: PickerLayout.headerHeight)
    }

    private func results(selected: PickerCursor<ID>?, commit: @escaping (Item) -> Void) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: PickerLayout.rowSpacing) {
                    if let status {
                        if status.kind == .info {
                            message(status.text)
                        } else {
                            FeedbackLabel(status.text, kind: status.kind)
                                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                                .padding(.horizontal, 12)
                        }
                    } else if items.isEmpty {
                        message(language.text(isUpdating ? .loading : list.presentation.empty))
                    }
                    ForEach(items, id: id) { item in
                        let itemID = item[keyPath: id]
                        let isSelected = selected?.id == itemID
                        let content = row(item, isSelected)
                            .frame(height: list.rowHeight)
                            .modifier(ListResultAppearance(isSelected: isSelected))
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        if Preview.self == EmptyView.self {
                            Button { commit(item) } label: { content }.buttonStyle(.plain)
                        } else {
                            content
                                .onTapGesture(count: 2) { commit(item) }
                                .onTapGesture { cursor = PickerCursor(id: itemID, index: selected?.index ?? 0) }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { commit(item) }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .padding(PickerLayout.listPadding)
            .onChange(of: selected, initial: true) { _, result in
                if let result { proxy.scrollTo(result.id) }
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(verbatim: text).font(.system(size: 13)).foregroundStyle(VellumColors.mutedColor)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: list.rowHeight, alignment: .leading)
            .padding(.horizontal, 12)
    }
}

private struct PickerLayout {
    static let headerHeight: CGFloat = 46
    static let rowSpacing: CGFloat = 2
    static let listPadding: CGFloat = 6
    let top: CGFloat
    let width: CGFloat
    let height: CGFloat
    let listWidth: CGFloat?

    init(_ list: ReaderList, size: CGSize, count: Int) {
        top = min(76, size.height * 0.12)
        let room = max(0, size.height - top - Self.headerHeight - 1 - 28)
        let available = max(0, size.width - 48)
        func rows(_ count: Int) -> CGFloat {
            let content = CGFloat(count) * (list.rowHeight + Self.rowSpacing) - Self.rowSpacing
            return min(content + 2 * Self.listPadding, room)
        }

        switch list {
        case .tabs:
            width = min(680, available)
            // Keep the page still as matches narrow. Only an empty search has no preview.
            height = rows(count == 0 ? 1 : 6)
            listWidth = (width * 0.56).rounded()
        case .highlights:
            width = min(940, available)
            height = min(520, room)
            listWidth = min(388, max(0, width - 1) * 0.43)
        case .quickOpen, .conversationHistory, .explanationHistory:
            width = min(620, available)
            // Keep the field and viewport stable while asynchronous PDF results arrive.
            height = rows(list == .quickOpen ? 8 : min(6, max(1, count)))
            listWidth = nil
        }
    }
}
