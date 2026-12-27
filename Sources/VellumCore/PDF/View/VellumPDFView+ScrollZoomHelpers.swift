@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func currentHorizontalOrigin() -> CGFloat? {
        pdfScrollView?.contentView.bounds.origin.x
    }

    func horizontalOriginIfVisible(_ rect: NSRect, on page: PDFPage) -> CGFloat? {
        guard let scrollView = pdfScrollView, let documentView = scrollView.documentView,
              let rectInView = viewRect(for: rect, on: page) else { return nil }
        let target = convert(rectInView, to: documentView)
        let viewport = scrollView.contentView.bounds
        guard target.minX >= viewport.minX, target.maxX <= viewport.maxX else { return nil }
        return viewport.origin.x
    }

    func restoreHorizontalOrigin(_ originX: CGFloat?) {
        guard let originX, let scrollView = pdfScrollView else { return }

        let clipView = scrollView.contentView
        let documentSize = scrollView.documentView?.bounds.size ?? .zero
        let maxX = max(0, documentSize.width - clipView.bounds.width)
        let clampedX = ScrollGeometry.restoredCoordinate(
            origin: originX,
            contentLength: documentSize.width,
            viewportLength: clipView.bounds.width,
            maxValue: maxX
        )

        clipView.scroll(to: NSPoint(x: clampedX, y: clipView.bounds.origin.y))
        scrollView.reflectScrolledClipView(clipView)
    }

    func stopScrollAnimation() {
        viewport.animation.clearScroll()
    }

    func correctZoomEdgeIfNeeded(in scrollView: NSScrollView) {
        let animation = viewport.animation
        guard animation.zoomPageFitPhase == .widthBottom,
              animation.zoomTargetScale != nil,
              !animation.applyingZoomScale, !animation.correctingZoomEdge,
              window?.inLiveResize != true,
              let page = animation.zoomAnchor?.page else { return }
        animation.correctingZoomEdge = true
        defer { animation.correctingZoomEdge = false }
        guard let target = pageEdgeOrigin(for: page, edge: .bottom, in: scrollView) else { return }
        let clip = scrollView.contentView
        let origin = clip.bounds.origin
        guard abs(origin.y - target) > 0.1 else { return }
        clip.scroll(to: NSPoint(x: origin.x, y: target))
        scrollView.reflectScrolledClipView(clip)
    }

    func stopZoomState() {
        viewport.animation.clearZoom()
    }

    @discardableResult
    func applyWidthFitScaleNow(for page: PDFPage? = nil) -> Bool {
        guard let fitScale = widthFitScale(for: page) else { return false }

        autoScales = false
        scaleFactor = fitScale
        layoutDocumentView()
        needsDisplay = true
        return true
    }

    func widthFitScale(for explicitPage: PDFPage? = nil) -> CGFloat? {
        guard let page = explicitPage ?? currentPage ?? currentDestination?.page ?? document?.page(at: 0),
              let viewportSize = fitViewportSize(),
              let pageSize = displaySize(for: page) else { return nil }

        return ZoomGeometry.widthFitScale(
            viewportSize: viewportSize,
            pageSize: pageSize,
            minimum: minimumZoomScale,
            maximum: maximumZoomScale
        )
    }

    func pageFitScale(for page: PDFPage) -> CGFloat? {
        guard let viewportSize = fitViewportSize(),
              let pageSize = displaySize(for: page) else { return nil }

        return ZoomGeometry.pageFitScale(
            viewportSize: viewportSize,
            pageSize: pageSize,
            minimum: minimumZoomScale,
            maximum: maximumZoomScale
        )
    }

    func fitViewportSize() -> NSSize? {
        guard window != nil, let scrollView = pdfScrollView else { return nil }

        layoutSubtreeIfNeeded()
        scrollView.layoutSubtreeIfNeeded()

        let viewportSize = scrollView.contentView.frame.size
        guard viewportSize.width > 100, viewportSize.height > 100 else { return nil }

        return viewportSize
    }

    func displaySize(for page: PDFPage) -> NSSize? {
        ZoomGeometry.displaySize(bounds: page.bounds(for: displayBox), rotation: page.rotation)
    }

    func clampedScale(_ scale: CGFloat) -> CGFloat {
        ZoomGeometry.clampedScale(scale, minimum: minimumZoomScale, maximum: maximumZoomScale)
    }

    func isSameViewportSize(_ lhs: NSSize, _ rhs: NSSize) -> Bool {
        ZoomGeometry.isSameViewportSize(lhs, rhs)
    }

    func pageCenterDestination(for page: PDFPage) -> PDFDestination {
        let bounds = page.bounds(for: displayBox)
        return PDFDestination(page: page, at: NSPoint(x: bounds.midX, y: bounds.midY))
    }

    func centerDestination() -> PDFDestination? {
        guard let scrollView = pdfScrollView else { return currentDestination }

        let clipView = scrollView.contentView
        let visibleCenter = NSPoint(x: clipView.bounds.midX, y: clipView.bounds.midY)
        let pointInPDFView = convert(visibleCenter, from: clipView)

        guard let page = page(for: pointInPDFView, nearest: true) else {
            return currentDestination
        }

        return PDFDestination(page: page, at: convert(pointInPDFView, to: page))
    }

    struct PageState {
        var page: PDFPage
        var pageIndex: Int
        var pointOnPage: NSPoint
    }

    func currentPageState() -> PageState? {
        guard let document,
              let scrollView = pdfScrollView else { return nil }

        let clipView = scrollView.contentView
        let visibleCenter = NSPoint(x: clipView.bounds.midX, y: clipView.bounds.midY)
        let pointInPDFView = convert(visibleCenter, from: clipView)

        guard let page = page(for: pointInPDFView, nearest: true) ?? currentPage else { return nil }

        return PageState(
            page: page,
            pageIndex: document.index(for: page),
            pointOnPage: convert(pointInPDFView, to: page)
        )
    }

    func topDestination(for page: PDFPage) -> PDFDestination {
        let geometry = PDFPageDisplayGeometry(page: page, box: displayBox)
        let point = geometry.pagePoint(forDisplayPoint: NSPoint(x: geometry.bounds.midX, y: geometry.bounds.maxY))
        return PDFDestination(page: page, at: point)
    }

    func centerBothAxes(on destination: PDFDestination, pageEdge: VerticalEdge? = nil) {
        guard let page = destination.page,
              let scrollView = pdfScrollView,
              let documentView = scrollView.documentView else {
            go(to: destination)
            return
        }

        let clipView = scrollView.contentView
        let pointInPDFView = convert(destination.point, from: page)
        let pointInDocument = convert(pointInPDFView, to: documentView)
        let documentSize = documentView.bounds.size
        let maxX = max(0, documentSize.width - clipView.bounds.width)
        let maxY = max(0, documentSize.height - clipView.bounds.height)
        let currentOrigin = clipView.bounds.origin
        let edgeOrigin = pageEdge.flatMap { pageEdgeOrigin(for: page, edge: $0, in: scrollView) }
        let next = NSPoint(
            x: ScrollGeometry.centeredCoordinate(
                point: pointInDocument.x,
                currentOrigin: currentOrigin.x,
                contentLength: documentSize.width,
                viewportLength: clipView.bounds.width,
                maxValue: maxX
            ),
            y: edgeOrigin ?? ScrollGeometry.centeredCoordinate(
                point: pointInDocument.y,
                currentOrigin: currentOrigin.y,
                contentLength: documentSize.height,
                viewportLength: clipView.bounds.height,
                maxValue: maxY
            )
        )

        clipView.scroll(to: next)
        scrollView.reflectScrolledClipView(clipView)
    }

    enum VerticalEdge {
        case top
        case bottom
    }

    struct ViewportLayout {
        let size: NSSize
        let fitsWidth: Bool
        let edge: VerticalEdge?
    }

    func viewportLayout(for page: PDFPage) -> ViewportLayout? {
        guard let fit = widthFitScale(for: page), let scroll = pdfScrollView else { return nil }
        let scale = viewport.animation.zoomTargetScale ?? scaleFactor
        let edge = [VerticalEdge.top, .bottom].first { isPinned($0, of: page, in: scroll) }
        return ViewportLayout(size: scroll.contentView.frame.size,
                              fitsWidth: abs(scale - fit) <= max(0.001, fit * 0.002), edge: edge)
    }

    func isPinned(_ edge: VerticalEdge, of page: PDFPage, in scrollView: NSScrollView) -> Bool {
        guard let y = pageEdgeOrigin(for: page, edge: edge, in: scrollView) else { return false }
        return abs(y - scrollView.contentView.bounds.origin.y) < 0.5
    }

    func pageEdgeOrigin(for page: PDFPage, edge: VerticalEdge, in scrollView: NSScrollView) -> CGFloat? {
        guard let documentView = scrollView.documentView else { return nil }
        let paper = convert(convert(page.bounds(for: displayBox), from: page), to: documentView)
        return (edge == .top) == documentView.isFlipped
            ? paper.minY : paper.maxY - scrollView.contentView.bounds.height
    }

    func visibleHorizontalRange(in scrollView: NSScrollView) -> ClosedRange<CGFloat>? {
        guard let documentView = scrollView.documentView, let document,
              let current = currentPageState() else { return nil }
        let clip = scrollView.contentView.bounds
        func paperBounds(_ page: PDFPage) -> NSRect {
            convert(convert(page.bounds(for: displayBox), from: page), to: documentView)
        }
        func range(for paper: NSRect) -> ClosedRange<CGFloat> {
            if paper.width <= clip.width + 0.5 {
                let centered = paper.midX - clip.width / 2
                return centered...centered
            }
            return paper.minX...(paper.maxX - clip.width)
        }

        var visible = range(for: paperBounds(current.page))
        for direction in [-1, 1] {
            var index = current.pageIndex + direction
            while index >= 0, index < document.pageCount, let page = document.page(at: index) {
                let paper = paperBounds(page)
                guard paper.maxY > clip.minY, paper.minY < clip.maxY else { break }
                let next = range(for: paper)
                visible = min(visible.lowerBound, next.lowerBound)...max(visible.upperBound, next.upperBound)
                index += direction
            }
        }
        return visible
    }

    func verticalScrollRange(in scrollView: NSScrollView) -> ClosedRange<CGFloat> {
        let clipView = scrollView.contentView
        let documentBounds = scrollView.documentView?.bounds ?? .zero
        let minimum = documentBounds.minY
        let maximum = max(minimum, documentBounds.maxY - clipView.bounds.height)
        guard let documentView = scrollView.documentView,
              let document,
              let firstPage = document.page(at: 0),
              let lastPage = document.page(at: document.pageCount - 1) else { return minimum...maximum }

        let firstPaper = convert(convert(firstPage.bounds(for: displayBox), from: firstPage), to: documentView)
        let lastPaper = convert(convert(lastPage.bounds(for: displayBox), from: lastPage), to: documentView)
        let top = documentView.isFlipped ? firstPaper.minY : firstPaper.maxY - clipView.bounds.height
        let bottom = documentView.isFlipped ? lastPaper.maxY - clipView.bounds.height : lastPaper.minY
        let origin = clipView.bounds.origin.y
        // PDFKit can leave a fitted page fractionally taller than its viewport.
        let overflow = documentView.isFlipped ? bottom - top : top - bottom
        guard overflow > 0.5 else {
            let pinned = min(max(origin, min(top, bottom)), max(top, bottom))
            return pinned...pinned
        }
        // Preserve a fitted final page's top alignment without permitting any further overscroll.
        if lastPaper.minY >= origin - 0.5, lastPaper.maxY <= origin + clipView.bounds.height + 0.5 {
            return documentView.isFlipped ? top...max(bottom, origin) : min(bottom, origin)...top
        }
        return min(top, bottom)...max(top, bottom)
    }

    func scrollToDocumentEdge(_ edge: VerticalEdge) {
        guard let scrollView = pdfScrollView,
              let document,
              let page = document.page(at: edge == .top ? 0 : document.pageCount - 1),
              let nextY = pageEdgeOrigin(for: page, edge: edge, in: scrollView) else { return }

        let clipView = scrollView.contentView
        let currentOrigin = clipView.bounds.origin

        clipView.scroll(to: NSPoint(x: currentOrigin.x, y: nextY))
        scrollView.reflectScrolledClipView(clipView)
    }

    var minimumZoomScale: CGFloat {
        minScaleFactor > 0 ? minScaleFactor : 0.1
    }

    var maximumZoomScale: CGFloat {
        maxScaleFactor > minimumZoomScale ? maxScaleFactor : 8
    }

    var pdfScrollView: NSScrollView? {
        findScrollView(in: self)
    }

    func findScrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView {
            return scrollView
        }

        for subview in view.subviews {
            if let scrollView = findScrollView(in: subview) {
                return scrollView
            }
        }

        return nil
    }
}
