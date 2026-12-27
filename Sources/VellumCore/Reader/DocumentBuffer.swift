import PDFKit

/// All copies of one tab share its live attachment. Explicit replacement gets
/// a new buffer; a cold wake preserves the session only for the same revision.
final class DocumentBuffer: Equatable {
    private enum Storage {
        case resident(PDFDocument?)
        case cold(ColdPDFSource)
    }

    private var storage: Storage
    @MainActor private var readingSession: ReaderSession?

    var document: PDFDocument? {
        guard case .resident(let document) = storage else { return nil }
        return document
    }

    var coldSource: ColdPDFSource? {
        guard case .cold(let source) = storage else { return nil }
        return source
    }

    @MainActor var session: ReaderSession {
        if let readingSession { return readingSession }
        let new = ReaderSession()
        readingSession = new
        return new
    }

    init(document: PDFDocument?) {
        storage = .resident(document)
    }

    init(source: ColdPDFSource) {
        storage = .cold(source)
    }

    @MainActor
    func cool(at url: URL, protecting editors: ExternalDocuments) -> Bool {
        guard let document, !document.isEncrypted, !document.isLocked,
              !editors.uses(document), let writer = PDFAnnotationPersistence.existing(for: document),
              let source = writer.coldSource(at: url, pageCount: document.pageCount) else { return false }
        if let renderer = readingSession?.renderer, !renderer.detachForEviction(of: document) { return false }
        AnnotationEngine.detach(from: document)
        writer.onPrepareToClose = nil
        storage = .cold(source)
        return true
    }

    @MainActor
    func wake(with document: PDFDocument, at url: URL) {
        if let revision = coldSource?.revision, !revision.matches(url) {
            readingSession?.reset()
        }
        storage = .resident(document)
    }

    static func == (lhs: DocumentBuffer, rhs: DocumentBuffer) -> Bool {
        lhs === rhs || (lhs.document === rhs.document && lhs.coldSource === rhs.coldSource)
    }
}
