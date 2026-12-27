import Foundation
import PDFKit

struct PDFTab: Identifiable, Equatable {
    let id: UUID
    var url: URL?
    let openedVia: URL?
    var buffer: DocumentBuffer
    var snapshot: ReaderSnapshot?

    var document: PDFDocument? { buffer.document }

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

    mutating func restoreSnapshot(_ snapshot: ReaderSnapshot?) {
        self.snapshot = snapshot ?? .initial
        if let document, document.pageCount > 0, let pageIndex = self.snapshot?.pageIndex,
           !(0..<document.pageCount).contains(pageIndex) {
            self.snapshot?.pageIndex = min(max(0, pageIndex), document.pageCount - 1)
            self.snapshot?.scrollOrigin = nil
        }
    }
}
