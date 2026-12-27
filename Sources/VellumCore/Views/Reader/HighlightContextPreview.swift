@preconcurrency import PDFKit
import Combine
import SwiftUI

/// The thumbnail is oriented like the displayed crop box. Only the SwiftUI
/// viewport is cropped; a move within the same page can reuse the raster.
struct HighlightPreviewCrop {
    let pageSize: CGSize
    let window: CGSize
    let offsetY: CGFloat
    let focus: CGRect

    init?(geometry: PDFPageDisplayGeometry, bounds: CGRect, available: CGSize) {
        let page = geometry.bounds
        guard page.width > 0, page.height > 0, available.width > 0, available.height > 0 else { return nil }
        let rect = geometry.rect(forPageRect: bounds).intersection(page)
        let target = rect.isEmpty ? page : rect
        // Preserve both ends of every line and keep zoom stable across nearby
        // marks. Only back out further for a passage taller than the viewport.
        let widthScale = available.width / page.width
        let scale = min(widthScale, max(available.height / page.height, (available.height - 28) / target.height))
        pageSize = CGSize(width: page.width * scale, height: page.height * scale)
        window = CGSize(width: pageSize.width, height: min(pageSize.height, available.height))
        let displayed = CGRect(x: target.minX * scale, y: (page.height - target.maxY) * scale,
                               width: target.width * scale, height: target.height * scale)
        offsetY = min(max(0, displayed.midY - window.height / 2), pageSize.height - window.height)
        focus = rect.isEmpty ? .zero : displayed.offsetBy(dx: 0, dy: -offsetY)
    }
}

struct HighlightContextPreview: View {
    @Environment(\.appUILanguage) private var language
    @Environment(\.displayScale) private var displayScale
    @StateObject private var source = HighlightPageSource()
    @State private var detailHeight: CGFloat = 0
    let document: PDFDocument
    let item: HighlightListItem
    let accept: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let hasNotes = !item.note.isEmpty || !item.explanation.isEmpty
            let notesHeight = hasNotes ? min(geometry.size.height * 0.35, max(64, detailHeight)) : 0
            let box = CGSize(width: geometry.size.width - 40, height: geometry.size.height - notesHeight - 58)
            VStack(spacing: 0) {
                page(box: box)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(item.pageNumbers.map { language.text(.outlinePage($0)) }.joined(separator: " · "))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(VellumColors.mutedColor)
                    .padding(.bottom, 14)
                if hasNotes {
                    VellumDivider(axis: .horizontal)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if !item.note.isEmpty { detail(.highlightNote, text: item.note) }
                            if !item.explanation.isEmpty { detail(.aiSavedExplanation, text: item.explanation) }
                        }
                        .padding(.vertical, 12).padding(.horizontal, 18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { detailHeight = $0 }
                    }
                    .frame(height: notesHeight)
                    .id(item.id)
                }
            }
        }
        .background(VellumColors.backgroundColor)
        .onDisappear { source.cancel() }
    }

    private func detail(_ heading: AppText, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(language.text(heading)).font(.system(size: 11, weight: .medium)).foregroundStyle(VellumColors.mutedColor)
            Text(verbatim: text).font(.system(size: 13)).foregroundStyle(VellumColors.foregroundColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func page(box: CGSize) -> some View {
        if let number = item.pageNumbers.first, let page = document.page(at: number - 1),
           let crop = HighlightPreviewCrop(geometry: PDFPageDisplayGeometry(page: page, box: .cropBox),
                                           bounds: item.bounds, available: box) {
            let request = HighlightPageSource.Request(document: ObjectIdentifier(document), index: number - 1,
                                                      pixels: CGSize(width: crop.pageSize.width * displayScale,
                                                                     height: crop.pageSize.height * displayScale))
            Group {
                if let image = source.image, source.request == request {
                    Button(action: accept) {
                        Image(nsImage: image).resizable().interpolation(.high)
                            .frame(width: crop.pageSize.width, height: crop.pageSize.height)
                            .offset(y: -crop.offsetY)
                            .frame(width: crop.window.width, height: crop.window.height, alignment: .topLeading)
                            .overlay(alignment: .topLeading) {
                                if !crop.focus.isEmpty {
                                    RoundedRectangle(cornerRadius: 3)
                                        .strokeBorder(VellumColors.blueColor.opacity(0.9), lineWidth: 1.5)
                                        .frame(width: crop.focus.width + 8, height: crop.focus.height + 6)
                                        .offset(x: crop.focus.minX - 4, y: crop.focus.minY - 3)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 2))
                            .shadow(color: .black.opacity(0.24), radius: 6, y: 3)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.text(.referencePage(number)))
                } else if source.failed {
                    unavailable
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .onChange(of: request, initial: true) { source.load(request, from: document) }
            .onReceive(NotificationCenter.default.publisher(for: .vellumAnnotationsDidChange, object: document)) { _ in
                source.load(request, from: document)
            }
        } else {
            unavailable
        }
    }

    private var unavailable: some View {
        Text(language.text(.pagePreviewUnavailable))
            .font(.system(size: 13)).foregroundStyle(VellumColors.mutedColor)
    }
}

@MainActor
private final class HighlightPageSource: ObservableObject {
    struct Request: Equatable {
        let document: ObjectIdentifier
        let index: Int
        let pixels: CGSize
    }

    private let loader = PageOverviewThumbnailLoader()
    @Published private(set) var request: Request?
    var image: NSImage? { request.flatMap { loader.images[$0.index] } }
    var failed: Bool { request.map { loader.failedIndexes.contains($0.index) } ?? false }

    func load(_ request: Request, from document: PDFDocument) {
        if self.request?.index != request.index { loader.cancel() }
        self.request = request
        loader.update(document: document, pageIndexes: [request.index], selectedIndex: request.index,
                      maximumPixelSize: request.pixels) { [weak self] in self?.objectWillChange.send() }
    }

    func cancel() {
        loader.cancel()
        request = nil
    }
}
