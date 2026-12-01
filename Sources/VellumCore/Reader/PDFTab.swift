import Foundation
import PDFKit

struct PDFTab: Identifiable, Equatable {
    let id: UUID
    var url: URL?
    let openedVia: URL?
    var document: PDFDocument?
    var snapshot: ReaderSnapshot?

    var title: String {
        url?.deletingPathExtension().lastPathComponent ?? "Untitled"
    }

    init(id: UUID = UUID(), url: URL?, document: PDFDocument?, snapshot: ReaderSnapshot? = nil) {
        self.id = id
        self.url = (document?.documentURL ?? url)?.standardizedFileURL.resolvingSymlinksInPath()
        self.openedVia = url?.standardizedFileURL
        self.document = document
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
