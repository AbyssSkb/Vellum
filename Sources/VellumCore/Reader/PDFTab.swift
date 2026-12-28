import Foundation
import PDFKit

struct PDFTab: Identifiable, Equatable {
    let id: UUID
    // File identity is resolved on open or replacement, never while rendering a tab.
    private(set) var url: URL?
    let openedVia: URL?
    private(set) var buffer: DocumentBuffer
    var snapshot: ReaderSnapshot?

    var document: PDFDocument? { buffer.document }
    var pageCount: Int { document?.pageCount ?? buffer.coldSource?.pageCount ?? 0 }

    init(url: URL, openedVia: URL, source: ColdPDFSource) {
        id = UUID()
        self.url = url
        self.openedVia = openedVia.standardizedFileURL
        buffer = DocumentBuffer(source: source)
        snapshot = .initial
    }

    @MainActor
    mutating func wake(from url: URL, using loader: any PDFTabLoading) -> Bool {
        guard buffer.coldSource != nil else { return true }
        guard let loaded = loader.tab(for: url), let document = loaded.document, let target = loaded.url else {
            return false
        }
        buffer.wake(with: document, at: target)
        self.url = target
        restoreSnapshot(snapshot)
        return true
    }

    var title: String {
        url?.deletingPathExtension().lastPathComponent ?? "Untitled"
    }

    init(id: UUID = UUID(), url: URL?, document: PDFDocument?, snapshot: ReaderSnapshot? = nil) {
        self.id = id
        self.url = (document?.documentURL ?? url)?.standardizedFileURL.resolvingSymlinksInPath()
        self.openedVia = url?.standardizedFileURL
        buffer = DocumentBuffer(document: document)
        self.snapshot = snapshot
    }

    mutating func replaceDocument(with document: PDFDocument) {
        buffer = DocumentBuffer(document: document)
        if let target = document.documentURL {
            url = target.standardizedFileURL.resolvingSymlinksInPath()
        }
        if let snapshot { restoreSnapshot(snapshot) }
    }

    mutating func restoreSnapshot(_ snapshot: ReaderSnapshot?) {
        var restored = snapshot ?? .initial
        let count = pageCount
        if count > 0, !(0..<count).contains(restored.pageIndex) {
            restored.pageIndex = min(max(0, restored.pageIndex), count - 1)
            restored.scrollOrigin = nil
        }
        self.snapshot = restored
    }
}
