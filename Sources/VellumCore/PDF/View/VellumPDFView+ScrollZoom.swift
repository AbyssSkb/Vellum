@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func vimScroll(x: CGFloat, y: CGFloat) {
        finishPendingPositionRestore()
        stopZoomState()
        guard let scrollView = pdfScrollView else { return }
        searchController?.markReaderNavigated()
        invalidatePendingViewportNavigation()
        viewport.scroll(x: x, y: y, in: scrollView, on: self)
    }

    func vimMoveByPage(_ delta: Int) {
        finishPendingPositionRestore()
        guard let destination = viewport.pageDestination(movingBy: delta, on: self) else { return }
        let previous = readingDestination()

        searchController?.markReaderNavigated()
        stopViewportMovement()

        go(to: destination)
        centerBothAxes(on: destination)
        let generation = viewport.generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.viewport.generation == generation else { return }
            self.centerBothAxes(on: destination)
            self.scheduleReadingPositionReport(userNavigated: self.readingPositionChanged(from: previous))
        }
    }
}
