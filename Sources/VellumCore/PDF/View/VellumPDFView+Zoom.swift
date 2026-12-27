@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func vimZoom(by factor: CGFloat) {
        finishPendingPositionRestore()
        let baseScale = viewport.animation.zoomTargetScale ?? scaleFactor
        vimZoom(to: baseScale * factor)
    }

    func vimZoom(to targetScale: CGFloat) {
        beginZoom(.scale(targetScale))
    }

    func vimZoomToFit() {
        beginZoom(.fitWidth)
    }

    func vimZoomToPageFit() {
        beginZoom(.fitPage)
    }

    private func beginZoom(_ request: ViewportController.Zoom) {
        beginInteractionAtReadingPosition()
        searchController?.markReaderNavigated()
        viewport.zoom(request, on: self)
    }
}
