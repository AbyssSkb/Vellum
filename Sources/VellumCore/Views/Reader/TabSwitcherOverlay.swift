@preconcurrency import AppKit
import SwiftUI

struct TabSwitcherOverlay: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.appUILanguage) private var language
    @State private var query = ""

    var body: some View {
        let matches = appState.tabs.matchingPickerQuery(query) { $0.url?.path ?? $0.title }
        ReaderPicker(.tabs, query: $query, items: matches, id: \.id,
                     initialID: appState.selectedTabID, accept: open) { tab, selected in
            let isCurrent = tab.id == appState.selectedTabID
            HStack(spacing: 12) {
                ListResultLabel(title: tab.title,
                                detail: tab.url?.deletingLastPathComponent().path ?? language.text(.untitled),
                                isSelected: selected, detailTruncation: .middle)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(VellumColors.mutedColor)
                        .help(language.text(.currentTab)).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 60)
            .help(tab.url?.path ?? tab.title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tab.title)
            .accessibilityValue(isCurrent
                                ? [language.text(.currentTab), tab.url?.path].compactMap { $0 }.joined(separator: ", ")
                                : tab.url?.path ?? "")
        } preview: { tab, accept in
            TabPagePreview(tab: tab, accept: accept)
        }
    }

    private func open(_ tab: PDFTab) {
        appState.selectTab(tab.id, keepingTabSwitcherOpen: true)
        appState.dismissReaderList(.tabs)
    }
}

private struct TabPagePreview: View {
    @Environment(\.appUILanguage) private var language
    @Environment(\.displayScale) private var displayScale
    @StateObject private var previews = TabSwitcherPreviewStore()
    let tab: PDFTab
    let accept: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let box = CGSize(width: max(0, geometry.size.width - 48), height: max(0, geometry.size.height - 60))
            let index = min(max(tab.snapshot?.pageIndex ?? 0, 0), max(0, tab.pageCount - 1))
            let failed = previews.failedTabIDs.contains(tab.id) || tab.pageCount == 0
            let image = previews.images[tab.id]
            let size = failed ? box : paperSize(index: index, box: box, image: image)
            VStack(spacing: 14) {
                Button(action: accept) {
                    paper(image: image, failed: failed)
                        .frame(width: size.width, height: size.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityValue(failed ? language.text(.pagePreviewUnavailable) : "")
                .frame(width: box.width, height: box.height)
                if tab.pageCount > 0 {
                    Text("\(index + 1) / \(tab.pageCount)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(VellumColors.mutedColor)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .onChange(of: tab, initial: true) { update(box) }
            .onChange(of: box) { update(box) }
            .onChange(of: displayScale) { update(box) }
        }
        .onDisappear { previews.cancel() }
    }

    private func update(_ box: CGSize) {
        previews.update(tabs: [tab], maximumPixelSize: NSSize(width: box.width * displayScale, height: box.height * displayScale))
    }

    private func paperSize(index: Int, box: CGSize, image: NSImage?) -> CGSize {
        let size = image?.size ?? tab.document?.page(at: index).map { PDFPageDisplayGeometry(page: $0, box: .cropBox).bounds.size }
            ?? CGSize(width: 612, height: 792)
        let scale = min(box.width / max(1, size.width), box.height / max(1, size.height))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    @ViewBuilder
    private func paper(image: NSImage?, failed: Bool) -> some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high)
                .clipShape(RoundedRectangle(cornerRadius: 2))
                .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
        } else if failed {
            Text(language.text(.pagePreviewUnavailable))
                .font(.system(size: 13)).foregroundStyle(VellumColors.mutedColor)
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
}
