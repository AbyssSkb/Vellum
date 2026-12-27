@preconcurrency import AppKit
import SwiftUI

struct TabSwitcherOverlay: View {
    @Environment(\.appUILanguage) private var language
    @EnvironmentObject private var appState: AppState
    @StateObject private var previews = TabSwitcherPreviewStore()
    @State private var query = ""
    @State private var selectedIndex = 0

    private var matches: [PDFTab] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return appState.tabs }
        return appState.tabs.filter {
            ($0.url?.path ?? $0.title).localizedCaseInsensitiveContains(term)
        }
    }

    private func selectedTab(in matches: [PDFTab]) -> PDFTab? {
        matches.indices.contains(selectedIndex) ? matches[selectedIndex] : nil
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = TabSwitcherLayout(size: geometry.size)
            let matches = self.matches
            let selected = selectedTab(in: matches)
            VStack(spacing: 20) {
                searchHeader(count: matches.count)
                HStack(spacing: 26) {
                    tabList(matches, selectedID: selected?.id)
                        .frame(width: layout.listWidth)
                    pagePreview(tab: selected, layout: layout)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(VellumColors.borderColor.opacity(0.45)).frame(width: 1)
                        }
                }
                .frame(maxHeight: .infinity)
            }
            .padding(layout.padding)
            .frame(width: geometry.size.width, height: geometry.size.height)
            .background(VellumColors.backgroundColor)
            .onAppear {
                selectedIndex = appState.tabs.firstIndex { $0.id == appState.selectedTabID } ?? 0
                updatePreviews(for: selectedTab(in: matches), layout: layout)
            }
            .onChange(of: matches.count) { _, count in
                selectedIndex = min(selectedIndex, max(0, count - 1))
            }
            .onChange(of: selected) { _, tab in updatePreviews(for: tab, layout: layout) }
            .onChange(of: geometry.size) { _, _ in updatePreviews(for: selected, layout: layout) }
        }
        .onDisappear { previews.cancel() }
    }

    private func searchHeader(count: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16))
                .foregroundStyle(VellumColors.mutedColor)
                .frame(width: 20)
                .accessibilityHidden(true)
            ListSearchField(
                text: Binding(get: { query }, set: { query = $0; selectedIndex = 0 }),
                placeholder: language.text(.searchOpenTabs),
                font: .systemFont(ofSize: 18, weight: .regular),
                canFocus: { [weak appState] in appState?.presentedReaderList == .tabs },
                onMoveUp: { selectedIndex = max(0, selectedIndex - 1) },
                onMoveDown: { selectedIndex = max(0, min(matches.count - 1, selectedIndex + 1)) },
                onCommit: { if let tab = selectedTab(in: matches) { dismiss(committing: tab) } },
                onCancel: { dismiss(committing: nil) }
            )
            .frame(height: 36)
            ListMatchCount(count: count)
                .frame(minWidth: 24, alignment: .trailing)
                .accessibilityHidden(true)
            ListCloseButton { dismiss(committing: nil) }
        }
        .padding(.leading, 14)
        .padding(.bottom, 16)
        .overlay(alignment: .bottom) {
            Rectangle().fill(VellumColors.borderColor.opacity(0.65)).frame(height: 1)
        }
    }

    private func tabList(_ matches: [PDFTab], selectedID: PDFTab.ID?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if matches.isEmpty {
                        Text(language.text(.noMatchingTabs))
                            .font(.system(size: 13))
                            .foregroundStyle(VellumColors.mutedColor)
                            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                            .padding(.horizontal, 14)
                    }
                    ForEach(matches) { tab in
                        let choose = {
                            if let index = matches.firstIndex(where: { $0.id == tab.id }) { selectedIndex = index }
                        }
                        TabSwitcherRow(tab: tab, isSelected: tab.id == selectedID,
                                       isCurrent: tab.id == appState.selectedTabID)
                            .id(tab.id)
                            .onTapGesture(count: 2) { dismiss(committing: tab) }
                            .onTapGesture(perform: choose)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { choose() }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onAppear { if let selectedID { proxy.scrollTo(selectedID, anchor: .center) } }
            .onChange(of: selectedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func pagePreview(tab: PDFTab?, layout: TabSwitcherLayout) -> some View {
        VStack(spacing: 16) {
            ZStack {
                if let tab {
                    let failed = previews.failedTabIDs.contains(tab.id)
                    let size = failed ? layout.paperBox : layout.paperSize(for: tab, preview: previews.images[tab.id])
                    paper(tab: tab)
                        .frame(width: size.width, height: size.height)
                        .contentShape(Rectangle())
                        .onTapGesture { dismiss(committing: tab) }
                        .accessibilityLabel(tab.title)
                        .accessibilityValue(failed ? language.text(.pagePreviewUnavailable) : "")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { dismiss(committing: tab) }
                }
            }
            .frame(width: layout.paperBox.width, height: layout.paperBox.height)
            Group {
                if let tab, tab.pageCount > 0 {
                    let index = min(max(tab.snapshot?.pageIndex ?? 0, 0), tab.pageCount - 1)
                    Text("\(index + 1) / \(tab.pageCount)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(VellumColors.mutedColor)
                }
            }
            .frame(height: 16)
        }
    }

    @ViewBuilder
    private func paper(tab: PDFTab) -> some View {
        if let image = previews.images[tab.id] {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .clipShape(RoundedRectangle(cornerRadius: 2))
                .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
        } else if previews.failedTabIDs.contains(tab.id) {
            Text(language.text(.pagePreviewUnavailable))
                .font(.system(size: 13))
                .foregroundStyle(VellumColors.mutedColor)
                .multilineTextAlignment(.center)
        } else {
            RoundedRectangle(cornerRadius: 2).fill(VellumColors.panelElevatedColor)
                .overlay {
                    Image(systemName: "doc.text")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(VellumColors.mutedColor.opacity(0.4))
                }
        }
    }

    private func updatePreviews(for tab: PDFTab?, layout: TabSwitcherLayout) {
        guard appState.presentedReaderList == .tabs else { return }
        let scale = appState.readerWindow?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        previews.update(tabs: tab.map { [$0] } ?? [], maximumPixelSize: NSSize(
            width: layout.paperBox.width * scale,
            height: layout.paperBox.height * scale
        ))
    }

    private func dismiss(committing tab: PDFTab?) {
        guard appState.presentedReaderList == .tabs else { return }
        if let tab { appState.selectTab(tab.id, keepingTabSwitcherOpen: true) }
        appState.dismissReaderList(.tabs)
    }
}

private struct TabSwitcherLayout {
    let padding: CGFloat
    let listWidth: CGFloat
    let paperBox: CGSize

    init(size: CGSize) {
        padding = min(max(size.width * 0.036, 26), 40)
        let width = max(0, size.width - padding * 2)
        listWidth = min(360, max(0, width - 26) * 0.44)
        let paperWidth = max(0, width - listWidth - 26 - 40)
        paperBox = CGSize(width: paperWidth,
                          height: max(0, size.height - padding * 2 - 104))
    }

    func paperSize(for tab: PDFTab, preview: NSImage?) -> CGSize {
        let index = min(max(tab.snapshot?.pageIndex ?? 0, 0), max(0, tab.pageCount - 1))
        let size = tab.document?.page(at: index).map { PDFPageDisplayGeometry(page: $0, box: .cropBox).bounds.size }
            ?? preview?.size ?? CGSize(width: 612, height: 792)
        let scale = min(paperBox.width / max(1, size.width), paperBox.height / max(1, size.height))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

private struct TabSwitcherRow: View {
    @Environment(\.appUILanguage) private var language
    let tab: PDFTab
    let isSelected: Bool
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            ListResultLabel(title: tab.title,
                            detail: tab.url?.deletingLastPathComponent().path ?? language.text(.untitled),
                            isSelected: isSelected,
                            detailTruncation: .middle)
            if isCurrent {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(VellumColors.mutedColor)
                    .help(language.text(.currentTab))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 60)
        .modifier(ListResultAppearance(isSelected: isSelected))
        .help(tab.url?.path ?? tab.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.title)
        .accessibilityValue(isCurrent
                            ? [language.text(.currentTab), tab.url?.path].compactMap { $0 }.joined(separator: ", ")
                            : tab.url?.path ?? "")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
