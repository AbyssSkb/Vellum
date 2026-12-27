import PDFKit

/// Copies of a tab share one document attachment. Replacing the file creates a
/// new buffer, so callbacks from the old document can never target its successor.
final class DocumentBuffer: Equatable {
    private(set) var document: PDFDocument?
    @MainActor lazy var session = ReaderSession()

    init(document: PDFDocument?) {
        self.document = document
    }

    static func == (lhs: DocumentBuffer, rhs: DocumentBuffer) -> Bool {
        lhs.document === rhs.document
    }
}
