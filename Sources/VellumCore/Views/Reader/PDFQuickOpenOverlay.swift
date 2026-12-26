import SwiftUI

struct PDFQuickOpenOverlay: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.appUILanguage) private var language
    @ObservedObject var search: PDFQuickOpenSearch
    @State private var selectedURL: URL?

    private var selection: URL? { selectedURL ?? search.results.first }

    private var message: String? {
        switch search.failure {
        case .fzfMissing: return language.text(.fzfRequired)
        case .indexUnavailable: return language.text(.pdfIndexUnavailable)
        case .matchingFailed(let reason): return language.text(.pdfSearchFailed(reason))
        case nil:
            if search.hasFolderAccessFailure { return language.text(.pdfFolderAccessUnavailable) }
            if search.isLoading { return language.text(.loadingPDFFiles) }
            return search.results.isEmpty && !search.isSearching ? language.text(.noMatchingPDFFiles) : nil
        }
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                VellumColors.backgroundDeepColor.opacity(0.48)
                    .contentShape(Rectangle())
                    .onTapGesture { appState.dismissReaderList(.quickOpen) }

                VStack(spacing: 0) {
                    header
                    VellumDivider(axis: .horizontal)
                    resultsList
                        .frame(height: max(72, min(404, geometry.size.height - 196)))
                }
                .frame(maxWidth: 680)
                .background(VellumColors.panelColor)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(VellumColors.borderColor, lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.26), radius: 18, y: 8)
                .padding(.horizontal, 28)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, min(76, geometry.size.height * 0.12))
            }
        }
        .onChange(of: search.query) { _, _ in selectedURL = nil }
        .onChange(of: search.results) { _, urls in
            if let selectedURL, urls.contains(selectedURL) { return }
            selectedURL = urls.first
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 16))
                .foregroundStyle(VellumColors.mutedColor)
                .frame(width: 20)
                .accessibilityHidden(true)
            ListSearchField(
                text: $search.query,
                placeholder: language.text(.searchPDFFiles),
                font: .systemFont(ofSize: 15, weight: .regular),
                canFocus: { [weak appState] in appState?.presentedReaderList == .quickOpen },
                onMoveUp: { moveSelection(-1) },
                onMoveDown: { moveSelection(1) },
                onCommit: { if let selection { open(selection) } },
                onCancel: { appState.dismissReaderList(.quickOpen) }
            )
            .frame(height: 32)
            ListMatchCount(count: search.results.count)
                .frame(width: 40, alignment: .trailing)
            ListCloseButton { appState.dismissReaderList(.quickOpen) }
        }
        .padding(.horizontal, 18)
        .frame(height: 58)
        .background(VellumColors.backgroundColor)
    }

    private var resultsList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if let message {
                        Group {
                            if search.failure != nil || search.hasFolderAccessFailure {
                                FeedbackLabel(message, kind: search.failure == nil ? .warning : .error)
                            } else {
                                Text(verbatim: message)
                                    .font(.system(size: 13))
                                    .foregroundStyle(VellumColors.mutedColor)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .padding(.horizontal, 12)
                    }
                    ForEach(search.results, id: \.self) { url in
                        Button { open(url) } label: {
                            PDFQuickOpenRow(url: url, isSelected: url == selection)
                        }
                        .buttonStyle(.plain)
                        .id(url)
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.hidden)
            .onChange(of: selection) { _, url in
                if let url { proxy.scrollTo(url, anchor: .center) }
            }
        }
    }

    private func moveSelection(_ delta: Int) {
        guard !search.results.isEmpty else { return }
        let index = selection.flatMap { search.results.firstIndex(of: $0) } ?? 0
        selectedURL = search.results[min(max(0, index + delta), search.results.count - 1)]
    }

    private func open(_ url: URL) {
        guard !search.isSearching else { return }
        appState.openPDFQuickOpenResult(url)
    }
}

private struct PDFQuickOpenRow: View {
    let url: URL
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text")
                .font(.system(size: 15))
                .foregroundStyle(VellumColors.mutedColor)
                .frame(width: 20)
                .accessibilityHidden(true)
            ListResultLabel(title: url.lastPathComponent, detail: url.deletingLastPathComponent().path, isSelected: isSelected,
                            detailTruncation: .middle)
        }
        .padding(.horizontal, 12)
        .frame(height: 54)
        .modifier(ListResultAppearance(isSelected: isSelected))
        .help(url.path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(url.lastPathComponent)
        .accessibilityValue(url.deletingLastPathComponent().path)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
