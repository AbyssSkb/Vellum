@preconcurrency import AppKit
import PDFKit

@MainActor
final class PDFReaderContainer: NSView {
    private(set) var reader: VellumPDFView?
    var isSelected = false

    init(reader: VellumPDFView? = nil) {
        super.init(frame: reader?.frame ?? .zero)
        if let reader { attach(reader) }
    }

    func attach(_ reader: VellumPDFView) {
        self.reader = reader
        guard reader.superview !== self else { return }
        reader.autoresizingMask = []
        addSubview(reader)
        needsLayout = true
    }

    func discardReader() {
        reader?.prepareForDismantle()
        reader?.removeFromSuperview()
        reader = nil
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard let reader, reader.superview === self else { return }
        let readerFrame = bounds
        guard reader.frame != readerFrame else { return }
        let anchor = reader.viewport.pendingRestore == nil && !reader.bounds.isEmpty
            ? reader.centerDestination() : nil
        let layout = anchor?.page.flatMap { reader.viewportLayout(for: $0) }
        if anchor != nil {
            reader.stopViewportMovement()
        }
        reader.frame = readerFrame
        reader.layoutDocumentView()
        if let anchor, anchor.page?.document === reader.document {
            if layout?.fitsWidth == true { _ = reader.applyWidthFitScaleNow(for: anchor.page) }
            reader.centerBothAxes(on: anchor, pageEdge: layout?.edge)
            reader.scheduleReadingPositionReport()
        }
    }
}
