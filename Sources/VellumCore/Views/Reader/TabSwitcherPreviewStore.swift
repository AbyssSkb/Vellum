@preconcurrency import AppKit
@preconcurrency import PDFKit
import Combine

@MainActor
final class TabSwitcherPreviewStore: ObservableObject {
    private struct Preview {
        let loader: PageOverviewThumbnailLoader
        let pageIndex: Int
    }

    private struct ColdPreview {
        let source: ColdPDFSource
        let pageIndex: Int
        let size: NSSize
        let task: Task<Void, Never>
    }

    private var cold: [PDFTab.ID: ColdPreview] = [:]

    @Published private(set) var images: [PDFTab.ID: NSImage] = [:]
    @Published private(set) var failedTabIDs: Set<PDFTab.ID> = []
    private var previews: [PDFTab.ID: Preview] = [:]

    func update(tabs: [PDFTab], maximumPixelSize: NSSize) {
        let ids = Set(tabs.map(\.id))
        for id in previews.keys where !ids.contains(id) { remove(id) }
        for id in cold.keys where !ids.contains(id) { remove(id) }

        for tab in tabs {
            let id = tab.id
            guard tab.pageCount > 0,
                  maximumPixelSize.width > 0, maximumPixelSize.height > 0 else {
                remove(id)
                continue
            }
            let pageIndex = min(max(tab.snapshot?.pageIndex ?? 0, 0), tab.pageCount - 1)
            if let source = tab.buffer.coldSource {
                request(source, id: id, pageIndex: pageIndex, size: maximumPixelSize)
                continue
            }
            if cold[id] != nil { remove(id) }
            guard let document = tab.document else { continue }
            let previous = previews[id]
            let loader = previous?.loader ?? PageOverviewThumbnailLoader()
            if let previous, previous.pageIndex != pageIndex { loader.cancel() }
            previews[id] = Preview(loader: loader, pageIndex: pageIndex)
            // Only the loader knows whether the page's live overlays and pixels are still current.
            loader.update(document: document, pageIndexes: [pageIndex], selectedIndex: pageIndex,
                          maximumPixelSize: maximumPixelSize) { [weak self] in
                self?.displayPreview(for: id)
            }
            displayPreview(for: id)
        }
    }

    private func request(_ source: ColdPDFSource, id: PDFTab.ID, pageIndex: Int, size: NSSize) {
        if let current = cold[id], current.source === source, current.pageIndex == pageIndex,
           current.size.width >= size.width, current.size.height >= size.height,
           !failedTabIDs.contains(id) { return }
        remove(id)
        let task = Task { [weak self] in
            let pixels = await ColdPDFSource.Renderer.shared.preview(source, pageIndex: pageIndex, maximum: size)
            guard !Task.isCancelled, let self else { return }
            if let pixels {
                images[id] = NSImage(cgImage: pixels, size: .zero)
            } else {
                failedTabIDs.insert(id)
            }
        }
        cold[id] = ColdPreview(source: source, pageIndex: pageIndex, size: size, task: task)
    }

    private func displayPreview(for id: PDFTab.ID) {
        guard let preview = previews[id] else { return }
        let image = preview.loader.images[preview.pageIndex]
        if images[id] !== image { images[id] = image }
        let failed = preview.loader.failedIndexes.contains(preview.pageIndex)
        if failed != failedTabIDs.contains(id) {
            if failed { failedTabIDs.insert(id) } else { failedTabIDs.remove(id) }
        }
    }

    private func remove(_ id: PDFTab.ID) {
        cold.removeValue(forKey: id)?.task.cancel()
        previews.removeValue(forKey: id)?.loader.cancel()
        images.removeValue(forKey: id)
        failedTabIDs.remove(id)
    }

    func cancel() {
        cold.values.forEach { $0.task.cancel() }
        cold.removeAll()
        previews.values.forEach { $0.loader.cancel() }
        previews.removeAll()
        images.removeAll()
        failedTabIDs.removeAll()
    }
}
