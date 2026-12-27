import CoreGraphics
import Darwin
import Foundation

/// A direct-access file provider acquired while opening or cooling the tab.
/// The switcher can draw from it without resolving a path or waking PDFKit.
final class ColdPDFSource: @unchecked Sendable {
    private let provider: CGDataProvider
    let pageCount: Int
    let revision: PDFAnnotationPersistence.FileSignature?

    init?(file: PDFAnnotationPersistence.FileSignature.OpenFile, pageCount: Int? = nil,
          revision: PDFAnnotationPersistence.FileSignature? = nil) {
        // A URL provider may reopen the path on its first read. Retain only
        // the already-authorized descriptor, even across renames and unlinks.
        var callbacks = CGDataProviderDirectCallbacks(
            version: 0, getBytePointer: nil, releaseBytePointer: nil,
            getBytesAtPosition: { info, buffer, offset, count in
                guard let info else { return 0 }
                let file = Unmanaged<FileHandle>.fromOpaque(info).takeUnretainedValue()
                return max(0, pread(file.fileDescriptor, buffer, count, offset))
            },
            releaseInfo: { info in
                if let info { Unmanaged<FileHandle>.fromOpaque(info).release() }
            }
        )
        let retained = Unmanaged.passRetained(file.handle)
        guard let provider = CGDataProvider(directInfo: retained.toOpaque(), size: file.info.st_size,
                                            callbacks: &callbacks) else {
            retained.release()
            return nil
        }
        if let pageCount {
            self.pageCount = pageCount
        } else {
            // Validate the catalog for session error reporting. Don't construct
            // a PDFDocument, its read template or a writer for background tabs.
            guard let pdf = CGPDFDocument(provider) else { return nil }
            self.pageCount = pdf.numberOfPages
        }
        self.provider = provider
        self.revision = revision
    }

    actor Renderer {
        static let shared = Renderer()

        func preview(_ source: ColdPDFSource, pageIndex: Int, maximum: CGSize) -> CGImage? {
            guard !Task.isCancelled, let pdf = CGPDFDocument(source.provider),
                  !pdf.isEncrypted || pdf.isUnlocked, let page = pdf.page(at: pageIndex + 1) else { return nil }
            let box = page.getBoxRect(.cropBox)
            let rotated = page.rotationAngle % 180 != 0
            let width = rotated ? box.height : box.width
            let height = rotated ? box.width : box.height
            guard width > 0, height > 0, width.isFinite, height.isFinite else { return nil }
            let scale = min(min(4096, maximum.width) / width, min(4096, maximum.height) / height)
            guard scale.isFinite, scale > 0 else { return nil }
            let bounds = CGRect(x: 0, y: 0, width: ceil(width * scale), height: ceil(height * scale))
            guard !Task.isCancelled, let context = CGContext(
                data: nil, width: Int(bounds.width), height: Int(bounds.height), bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return nil }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(bounds)
            context.concatenate(page.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            return context.makeImage()
        }
    }
}
