@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func readingDestination() -> PDFDestination? {
        guard let document, let snapshot = snapshot(), let page = document.page(at: snapshot.pageIndex) else { return nil }
        return PDFDestination(page: page, at: snapshot.pointOnPage)
    }

    func readingPositionChanged(from previous: PDFDestination?) -> Bool {
        guard let previous, let current = readingDestination() else { return false }
        return current.page !== previous.page || abs(current.point.x - previous.point.x) > 0.5
            || abs(current.point.y - previous.point.y) > 0.5
    }

    func pinReadingSection(at destination: PDFDestination) {
        viewport.pendingReadingNavigation = false
        appState?.updateOutlineReadingPosition(destination, from: self, userNavigated: true, pinSection: true)
        scheduleReadingPositionReport()
    }

    func scheduleReadingPositionReport(userNavigated: Bool = false) {
        guard let document else { return }
        viewport.pendingReadingNavigation = viewport.pendingReadingNavigation || userNavigated
        viewport.persistence.pendingReport?.cancel()
        let workItem = DispatchWorkItem { [weak self, weak document] in
            MainActor.assumeIsolated {
                guard let self, let document, self.document === document,
                      !self.isPageOverviewActive, self.overlays.finishingPageOverviewGeneration == nil,
                      self.viewport.pendingRestore == nil,
                      let destination = self.readingDestination() else { return }
                let userNavigated = self.viewport.pendingReadingNavigation
                self.viewport.pendingReadingNavigation = false
                self.appState?.updateOutlineReadingPosition(destination, from: self, userNavigated: userNavigated)
            }
        }
        viewport.persistence.pendingReport = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    func snapshot() -> ReaderSnapshot? {
        guard let document else { return nil }

        if let scrollView = pdfScrollView {
            let clipView = scrollView.contentView
            let visibleCenter = NSPoint(x: clipView.bounds.midX, y: clipView.bounds.midY)
            let pointInPDFView = convert(visibleCenter, from: clipView)

            if let page = page(for: pointInPDFView, nearest: true) {
                return ReaderSnapshot(
                    pageIndex: document.index(for: page),
                    pointOnPage: convert(pointInPDFView, to: page),
                    scrollOrigin: clipView.bounds.origin,
                    scaleFactor: scaleFactor,
                    autoScales: autoScales
                )
            }
        }

        guard let destination = currentDestination,
              let page = destination.page else { return nil }

        return ReaderSnapshot(
            pageIndex: document.index(for: page),
            pointOnPage: destination.point,
            scrollOrigin: nil,
            scaleFactor: scaleFactor,
            autoScales: autoScales
        )
    }

    func restore(_ snapshot: ReaderSnapshot?, previousLayout: ViewportLayout? = nil) {
        viewport.restore(snapshot, previousLayout: previousLayout, in: self)
    }

    func beginInteractionAtReadingPosition(cancelNativeScroll: Bool = true) {
        // Applying a pending restore already interrupts native scrolling and invalidates its retries.
        if !finishPendingPositionRestore() {
            invalidatePendingViewportNavigation(cancelNativeScroll: cancelNativeScroll)
        }
    }

    @discardableResult
    func finishPendingPositionRestore() -> Bool {
        viewport.finishRestore(in: self)
    }

    func invalidatePendingViewportNavigation(cancelNativeScroll: Bool = true) {
        if cancelNativeScroll, let scrollView = pdfScrollView {
            PDFNativeScrollBoundsConstraint.cancel(in: scrollView)
        }
        viewport.invalidateNavigation()
        for overlay in subviews.compactMap({ $0 as? PageOverviewOverlayView }) where overlay.dismissed {
            overlay.dismiss(animated: false)
        }
    }

    func stopViewportMovement() {
        invalidatePendingViewportNavigation()
        stopScrollAnimation()
        stopZoomState()
    }

    @discardableResult
    func applySnapshotPosition(_ snapshot: ReaderSnapshot, page: PDFPage, previousLayout: ViewportLayout?) -> NSSize? {
        let viewportSize = fitViewportSize()
        let resized = if let previousLayout, let viewportSize {
            !isSameViewportSize(previousLayout.size, viewportSize)
        } else { false }
        autoScales = false
        if snapshot.autoScales || (resized && previousLayout?.fitsWidth == true) {
            _ = applyWidthFitScaleNow(for: page)
        } else {
            scaleFactor = snapshot.scaleFactor
            layoutDocumentView()
            needsDisplay = true
        }

        let destination = PDFDestination(page: page, at: snapshot.pointOnPage)
        if resized {
            centerBothAxes(on: destination, pageEdge: previousLayout?.edge)
        } else {
            go(to: destination)
            restoreScrollOrigin(snapshot.scrollOrigin)
        }
        return viewportSize
    }

    func applyInitialDocumentPositionOnce() -> (viewportSize: NSSize?, didApplyZoom: Bool) {
        let viewportSize = fitViewportSize()
        let didApplyZoom = applyInitialZoomBehavior(for: document?.page(at: 0))
        if didApplyZoom {
            goToFirstPage(nil)
            scrollToDocumentEdge(.top)
        }
        return (viewportSize, didApplyZoom)
    }

    @discardableResult
    func applyInitialZoomBehavior(for page: PDFPage?) -> Bool {
        switch AppPreferences.openFileZoomBehavior() {
        case .fitWidth:
            return applyWidthFitScaleNow(for: page)
        case .fitPage:
            guard let page,
                  let fitScale = pageFitScale(for: page) else { return false }
            autoScales = false
            scaleFactor = fitScale
            layoutDocumentView()
            needsDisplay = true
            return true
        }
    }

    func restoreScrollOrigin(_ origin: NSPoint?) {
        guard let origin, let scrollView = pdfScrollView else { return }
        stopScrollAnimation()

        let clipView = scrollView.contentView
        let restoredBounds = clipView.constrainBoundsRect(NSRect(origin: origin, size: clipView.bounds.size))
        clipView.scroll(to: restoredBounds.origin)
        scrollView.reflectScrolledClipView(clipView)
    }
}
