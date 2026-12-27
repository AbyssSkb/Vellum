import ObjectiveC
import PDFKit

protocol PDFTabLoading {
    func tab(for url: URL) -> PDFTab?
    func backgroundTab(for url: URL) -> PDFTab?
}

extension PDFTabLoading {
    func backgroundTab(for url: URL) -> PDFTab? { tab(for: url) }
}

struct PDFDocumentLoader: PDFTabLoading {
    static func failureReason(for url: URL) -> AppText {
        do {
            _ = try Data(contentsOf: url, options: .mappedIfSafe)
            return .fileUnparseable
        } catch {
            let error = error as NSError
            guard error.domain == NSCocoaErrorDomain else { return .fileCannotRead }
            switch error.code {
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                return .fileMissing
            case NSFileReadNoPermissionError:
                return .filePermissionDenied
            default:
                return .fileCannotRead
            }
        }
    }

    func backgroundTab(for url: URL) -> PDFTab? {
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let file = try? PDFAnnotationPersistence.FileSignature.OpenFile(target),
              let source = ColdPDFSource(file: file) else { return nil }
        return PDFTab(url: target, openedVia: url, source: source)
    }

    func tab(for url: URL) -> PDFTab? {
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        let persistence = PDFAnnotationPersistence(url: target)
        guard let document = PDFDocument(url: target) else { return nil }
        PDFReadSource.prepare(for: document)
        PDFAnnotationPersistence.register(document, state: persistence)
        return PDFTab(url: url, document: document, snapshot: .initial)
    }
}

// A copy made after layout can share materialized pages and their glyph caches
// with the reader. Keep an untouched template from the original open instead.
final class PDFReadSource: @unchecked Sendable {
    private nonisolated(unsafe) static var associatedKey: UInt8 = 0
    private let lock = NSLock()
    private let template: PDFDocument

    private init(_ template: PDFDocument) {
        self.template = template
    }

    fileprivate static func prepare(for document: PDFDocument) {
        guard !document.isEncrypted, let copy = document.copy() as? PDFDocument else { return }
        objc_setAssociatedObject(document, &associatedKey, PDFReadSource(copy), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    static func existing(for document: PDFDocument) -> PDFReadSource? {
        objc_getAssociatedObject(document, &associatedKey) as? PDFReadSource
    }

    func withDocument<T>(_ read: (PDFDocument) -> T) -> T? {
        autoreleasepool {
            // Only copying touches the shared template. Each worker owns its pages.
            guard let document = lock.withLock({ template.copy() as? PDFDocument }) else { return nil }
            return read(document)
        }
    }
}
