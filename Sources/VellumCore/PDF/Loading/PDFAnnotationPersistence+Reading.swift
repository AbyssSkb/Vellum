@preconcurrency import PDFKit

extension PDFAnnotationPersistence {
    // A path can point at a new PDF after verification. Keep the verified descriptor
    // alive for all lazy reads and confine this PDFKit instance to the caller's worker.
    func withVerifiedReadDocument<T>(_ read: (PDFDocument) -> T) -> T? {
        guard let handle = verifiedReadHandle() else { return nil }
        defer { try? handle.close() }
        return autoreleasepool {
            let url = URL(fileURLWithPath: "/dev/fd/\(handle.fileDescriptor)")
            guard let document = PDFDocument(url: url), !document.isLocked else { return nil }
            return read(document)
        }
    }
}
